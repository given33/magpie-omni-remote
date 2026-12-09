import test from "node:test";
import assert from "node:assert/strict";
import { createPublicKey, createHash, X509Certificate } from "node:crypto";
import { readFileSync } from "node:fs";
import vm from "node:vm";
import { temp, port, mobile } from "./helpers.mjs";
import { LinkServer } from "../lib/link-server.mjs";
import { writeState } from "../lib/state.mjs";
import { COOKIE } from "../lib/devices.mjs";
import { shellJs } from "../lib/mobile-shell.mjs";

const source = (path) => readFileSync(new URL("../../../" + path, import.meta.url), "utf8");
const tests = "Packages/T3MobileCore/Tests/T3MobileCoreTests/";
const fixture = (name) => JSON.parse(source(tests + "Fixtures/" + name + ".json"));
const swift = source("Packages/T3MobileCore/Sources/T3MobileCore/ProtocolTypes.swift");
const constant = (name) => {
  const value = new RegExp(`\\b${name} = "([^"\\n]+)"`).exec(swift)?.[1];
  assert.ok(value, `missing Swift wire constant ${name}`);
  return value;
};

test("Swift fixed public point, DER, pin and safety code agree with Node crypto", () => {
  const vector = source(tests + "FingerprintTests.swift");
  const field = (n) => vector.match(new RegExp(`let ${n}\\s*=\\s*"([^"]+)"`))[1];
  const point = Buffer.from(field("point").replaceAll(" ", ""), "hex");
  const pub = createPublicKey({ format: "jwk", key: { kty: "EC", crv: "P-256",
    x: point.subarray(1, 33).toString("base64url"), y: point.subarray(33).toString("base64url") } });
  const der = pub.export({ format: "der", type: "spki" });
  const hash = createHash("sha256").update(der).digest();
  assert.equal(der.toString("hex"), (field("prefix") + field("point")).replaceAll(" ", ""));
  assert.equal(hash.toString("base64url"), field("pin"));
  assert.equal(hash.subarray(0, 8).toString("hex").toUpperCase().match(/.{4}/g).join(" "), field("safety"));
  const leaf = fixture("leaf"), cert = new X509Certificate(Buffer.from(leaf.der, "base64"));
  assert.equal(cert.publicKey.asymmetricKeyDetails.namedCurve, "prime256v1");
  assert.ok(cert.verify(cert.publicKey));
  assert.equal(createHash("sha256").update(cert.publicKey.export({type:"spki",format:"der"})).digest("base64url"), leaf.pin);
  assert.equal(leaf.pin, fixture("hello").fingerprint);
});

test("Swift paths, response fixtures and cookie match an actual pinned LinkServer exchange", async (t) => {
  const h = temp(); t.after(h.clean);
  const p = await port(), ctx = {stateDir:h.dir, getServerInfo:()=>({environmentId:"test-env"}), issueLocalSession:async()=>null};
  const svc = new LinkServer(ctx,{host:"127.0.0.1",port:p,name:"Desk"});
  writeState(h.dir,"family-route.json",fixture("sync").family);
  await svc.start(); t.after(()=>svc.stop());
  const req = async (n, opts) => { const r = await mobile(p,svc.ident.fingerprint,constant(n),opts); assert.equal(r.status,200); return r; };
  const hello = (await req("hello")).json(), pair = (await req("pair",{method:"POST",body:{code:svc.pair.code,name:"Phone"}})).json();
  const headers = {authorization:"Bearer " + pair.token};
  assert.deepEqual((await req("hello", {headers})).json().family, fixture("sync").family);
  const web = await req("webSession",{method:"POST",headers}), sync = (await req("sync",{headers})).json();
  // Substitute only runtime values, never delete a key. Extra, missing, renamed and mistyped fields fail.
  const host = {...fixture("hello").host,id:svc.ident.id};
  assert.deepEqual(hello,{...fixture("hello"),appVersion:JSON.parse(source("hosts/t3-mobile-link/package.json")).version,host,fingerprint:svc.ident.fingerprint});
  assert.equal(typeof pair.deviceId,"string"); assert.match(pair.token,/^[\w-]{43}$/);
  assert.deepEqual(pair,{...fixture("pair"),host,deviceId:pair.deviceId,token:pair.token});
  assert.deepEqual(web.json(),{...fixture("web-session"),host});
  assert.equal(constant("cookie"),COOKIE); assert.equal(web.json().cookieName,COOKIE);
  assert.match(web.headers["set-cookie"][0], new RegExp(`^${COOKIE}=[\\w-]{43}; Path=/; Max-Age=3600; Secure; HttpOnly; SameSite=Strict$`));
  assert.ok(Number.isSafeInteger(sync.serverTimeMs)); assert.equal(sync.upstreamOk,false);
  assert.deepEqual(sync,{...fixture("sync"),host,serverTimeMs:sync.serverTimeMs,upstreamOk:false});
  assert.deepEqual((await req("unpair",{method:"POST",headers})).json(),{ok:true});
  const denied = await mobile(p,svc.ident.fingerprint,constant("sync"),{headers}); assert.equal(denied.status,401);
});

test("real mobile shell posts the Swift event fixture and preserves legacy browser call signatures", async () => {
  const messages = [], callbacks = new Map(), body = {};
  let drawer = null, notifyDrawer;
  const root = {hasAttribute:()=>false,classList:{contains:()=>true},style:{setProperty(){}}};
  class WS { constructor(url) { this.url = url; } addEventListener(k,f) { callbacks.set(k,f); } }
  const window = {WebSocket:WS, webkit:{messageHandlers:{[constant("handler")]:{postMessage:m=>messages.push(m)}}}, fetch:async()=>({status:401,url:"https://example.com/"})};
  vm.runInNewContext(shellJs,{window,URL,location:new URL("https://example.com/thread"),document:{title:"Thread",documentElement:root,head:{},body,querySelector:selector=>selector.includes('data-mobile="true"') ? drawer : null},
    innerHeight:800,innerWidth:390,setTimeout:()=>0,clearTimeout(){},history:{pushState(){},replaceState(){}},addEventListener(){},MutationObserver:class {constructor(cb){this.cb=cb} observe(el,options){if(el===body && options.attributes) notifyDrawer=this.cb} disconnect(){}},getComputedStyle:()=>({getPropertyValue:()=>"#222222"})});
  drawer = {}; notifyDrawer(); notifyDrawer();
  drawer = null; notifyDrawer();
  new window.WebSocket("wss://example.com/ws"); callbacks.get("open")(); callbacks.get("close")(); await window.fetch("/");
  assert.deepEqual(JSON.parse(JSON.stringify(messages)),fixture("events"));
  const bridge = window.__T3_MOBILE_BRIDGE__;
  for (const [name,arity] of Object.entries({toggleSidebar:0,insertDraft:1,setKeyboard:2,reconnect:0,openRoute:1,voiceEvent:1})) {
    assert.equal(bridge[name].length,arity);

  }
});

test("native app uses the pinned socket and does not add host-specific ATS exceptions", () => {
  const plist = source("MagpieOmni/Resources/Info.plist");
  assert.doesNotMatch(plist, /NSExceptionDomains|NSAllowsLocalNetworking/);
  assert.match(plist, /<key>NSAllowsArbitraryLoads<\/key>\s*<true\/>/);
  const transport = source("MagpieOmni/Features/T3Code/Connection/T3PinnedTransport.swift");
  assert.match(transport, /parts.scheme = "wss"/);
  assert.match(transport, /session.webSocketTask/);
});

test("relay fixtures: bearer/cookie auth, write gate, retry, peer-only receipt and escaped inbox", async (t) => {
  const nodes=[];
  for (const role of ["local","cloud"]) {
    const h=temp();t.after(h.clean);const p=await port();
    const svc=new LinkServer({stateDir:h.dir,getServerInfo:()=>({environmentId:"test-env"}),issueLocalSession:async()=>null},
      {enabled:true,host:"127.0.0.1",port:p,role,taskSync:{enabled:true,role}});
    await svc.start();t.after(()=>svc.stop());const req=(path,opts)=>mobile(p,svc.ident.fingerprint,path,opts);
    const pair=(await req(constant("pair"),{method:"POST",body:{code:svc.pair.code,name:"Phone"}})).json();
    const headers={authorization:"Bearer "+pair.token};const web=await req(constant("webSession"),{method:"POST",headers});
    const cookie={cookie:web.headers['set-cookie'][0].split(';')[0]};nodes.push({svc,req,headers,cookie});
  }
  const [a,b]=nodes;a.svc.relay.transport=async m=>b.svc.relay.receive(structuredClone(m));
  const body={handoffId:"test-request",threadId:"thread-one",targetRole:"cloud",title:"<user text>"};
  const post=headers=>({method:'POST',headers,body});
  assert.equal((await a.req(constant('relayStatus'))).status,401);assert.equal((await a.req(constant('handoff'),post({}))).status,401);
  assert.deepEqual((await a.req(constant('relayStatus'),{headers:a.cookie})).json(),fixture('relay'));
  assert.deepEqual((await a.req(constant('sync'),{headers:a.headers})).json().relay,fixture('relay'));
  assert.equal((await a.req(constant('handoff'),post(a.headers))).status,403);
  await a.svc.configure({actions:true});assert.equal((await a.req(constant('checkpoint'),post(a.headers))).status,200);
  for(const headers of [a.headers,a.cookie]) {const r=await a.req(constant('handoff'),post(headers));assert.equal(r.status,200);assert.deepEqual(r.json(),fixture('handoff'));}
  assert.equal((await b.req(constant('claims')+body.handoffId,{headers:b.headers})).json().targetRoute,fixture('handoff').targetRoute);
  assert.equal((await b.req(fixture('handoff').targetRoute)).status,401);
  assert.match((await b.req(fixture('handoff').targetRoute,{headers:b.cookie})).text,/&lt;user text&gt;/);
  assert.equal(b.svc.relay.lease.list('claims').length,1);
  assert.equal((await a.req(constant('handoff'),{...post(a.headers),body:{...body,threadId:'different'}})).status,409);
});


test("iOS network rules retain same-origin uploads and local image previews without widening navigation", () => {
  const web = source("MagpieOmni/Features/T3Code/Views/OfficialWebView.swift");
  const block = new RegExp(web.match(/var rules = \[\["trigger": \["url-filter": "([^"\n]+)"/)[1]);
  const allow = /^https:\/\/uploads\.invalid(?::443)?\//;
  for (const url of ["https://uploads.invalid/api/attachments/upload/fixture", "https://uploads.invalid:443/api/attachments/upload/fixture"]) {
    assert.ok(block.test(url) && allow.test(url));
  }
  for (const url of ["blob:https://uploads.invalid/fixture", "data:image/png;base64,iVBORw0KGgo="]) assert.equal(block.test(url), false);
  for (const url of ["https://foreign.invalid/file", "https://uploads.invalid:444/file", "https://uploads.invalid.foreign.invalid/file", "ftp://uploads.invalid/file"]) {
    assert.ok(block.test(url) && !allow.test(url));
  }
  assert.ok(web.includes('for scheme in ["https", "wss"]'));
  assert.ok(web.includes('"^" + scheme + "://" + escaped + port + "/"'));
  assert.ok(web.includes('action.targetFrame?.isMainFrame == true'));
  assert.ok(web.includes('s.endpoint.matches(u)'));
  assert.ok(web.includes('willPerformHTTPRedirection'));
  assert.equal(web.includes('runOpenPanelWith'), false, "The browser must own the system file picker");
  for (const notification of ["keyboardWillShowNotification", "keyboardWillChangeFrameNotification", "keyboardWillHideNotification", "keyboardAnimationDurationUserInfoKey"]) assert.ok(web.includes(notification));
  const config = JSON.parse(source("hosts/t3-mobile-link/package.json"));
  assert.equal(config.version, "0.5.2");
  assert.equal(config.t3code.plugin.version, config.version);
});
