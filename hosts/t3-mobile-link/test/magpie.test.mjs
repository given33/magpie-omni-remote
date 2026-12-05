import test from "node:test";
import assert from "node:assert/strict";
import { writeFileSync, rmSync } from "node:fs";
import { join } from "node:path";
import { LinkServer } from "../lib/link-server.mjs";
import { magpieConfig } from "../lib/magpie.mjs";
import { temp, port, mobile } from "./helpers.mjs";

test("Magpie config rejects insecure or ambiguous provisioning endpoints", () => {
  const userInfo = new URL("https://magpie.example.invalid/"); userInfo.username = "fixture";
  assert.throws(() => magpieConfig({ url: userInfo.href, keyFile: "fixture" }), { status: 400 });
  for (const url of ["http://magpie.example.invalid/", "https://magpie.example.invalid", "https://magpie.example.invalid/?x=/", "https://magpie.example.invalid/#/"]) {
    assert.throws(() => magpieConfig({ url, keyFile: "fixture" }), { status: 400 });
  }
});
for (const role of ["local", "cloud"]) test(`Magpie ${role}: auth, actions, no-store, raw/env rotation, bounded failures and no key logging`, async t => {
  const h = temp(); t.after(h.clean);
  const keyFile = join(h.dir, "magpie.env"), p = await port();
  const svc = new LinkServer({ stateDir: h.dir }, { enabled: true, host: "127.0.0.1", port: p, role,
    magpie: { url: "https://magpie.example.invalid/", keyFile } });
  await svc.start(); t.after(() => svc.stop());
  const req = (headers = {}) => mobile(p, svc.ident.fingerprint, "/mobile/v1/magpie", { headers });
  assert.equal((await req()).status, 401);
  const paired = svc.devices.add("Fixture");
  const headers = { authorization: "Bearer " + paired.token };
  assert.equal((await req(headers)).status, 403);
  await svc.configure({ actions: true });
  const logs = [];
  for (const name of ["log", "warn", "error"]) t.mock.method(console, name, (...args) => logs.push(args.join(" ")));
  const syntheticKey = "fixture-only-value-never-a-credential";
  for (const content of [syntheticKey + "\n", "OTHER=ignored\nMAGPIE_WEB_KEY=" + syntheticKey + "\n", "MAGPIE_WEB_KEY='" + syntheticKey + "'\n", 'MAGPIE_WEB_KEY="' + syntheticKey + '"\n']) {
    writeFileSync(keyFile, content);
    const response = await req(headers);
    assert.equal(response.status, 200);
    assert.equal(response.headers["cache-control"], "no-store");
    assert.equal(response.headers["content-type"], "application/json");
    assert.deepEqual(response.json(), { version: 1, role: role === "cloud" ? "cloud" : "desktop", name: role === "cloud" ? "云端 Magpie" : "桌面 Magpie", url: "https://magpie.example.invalid/", webKey: syntheticKey });
  }
  svc.magpie.name = "Custom";
  assert.equal((await req(headers)).json().name, "Custom");
  const cookie = svc.devices.cookie(svc.devices.all()[0]);
  assert.equal((await req({ cookie: "t3m_session=" + cookie })).status, 200);
  for (const invalid of ["", " \n ", "MAGPIE_WEB_KEY=''", "MAGPIE_WEB_KEY=   ", "MAGPIE_WEB_KEY=\nOTHER=value", "OTHER=value", "x".repeat(4097), "two\nlines"]) {
    writeFileSync(keyFile, invalid);
    const response = await req(headers);
    assert.equal(response.status, 503);
    assert.deepEqual(response.json(), { error: "magpie-key-unavailable" });
    assert.ok(!response.text.includes(keyFile));
  }
  rmSync(keyFile);
  assert.deepEqual((await req(headers)).json(), { error: "magpie-key-unavailable" });
  svc.magpie = null;
  const absent = await req(headers);
  assert.equal(absent.status, 404);
  assert.deepEqual(absent.json(), { error: "magpie-not-configured" });
  assert.ok(!logs.join("\n").includes(syntheticKey));
  svc.magpieLimit.take = () => { const error = new Error("rate limited"); error.status = 429; throw error; };
  assert.equal((await req(headers)).status, 429);
});
