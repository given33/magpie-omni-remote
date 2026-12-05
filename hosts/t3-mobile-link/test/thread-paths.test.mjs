import test from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import { once } from "node:events";
import { requestUrl, Proxy } from "../lib/t3-proxy.mjs";

const base = "/api/orchestration/threads/";
const delegated = "thread%3Adelegated-task%3Acommand%253Amcp%253Ace11a1b1-6eb2-42f2-9c61-299667814a24%253Adelegate-task%253A60a59baf-7a5f-4599-af18-319b05ad26c4";
const accepted = [
  ...["", "/transcript", "/bounded", "/history?cursor=eyJ2IjoxfQ"].map(suffix => base + delegated + suffix),
  base + "thread%3Aproject%3Aabc/history",
];
const rejected = [
  ...["%252f", "%252e%252e", "%255c", "%2500", "%25253A", "%2f", "..", ".", "%5C", "%00", "%2E", "%253f", "%2523", "%251f", "%257f", "%3f", "%23", "%1f", "%7f", "%", "%C0%AF", "%25ZZ"].map(segment => base + segment + "/history"),
  "/api/projects/a%253Ab", "/api/auth/session%3A1", "/api/projects/a%3Ab",
  base + delegated + "/unknown", base + delegated + "/history/extra",
];
for (const path of accepted) test("thread URL preserves " + path, () => {
  const url = requestUrl(path);
  assert.equal(url.pathname + url.search, path);
});
for (const path of rejected) test("reject noncanonical " + path, () => {
  assert.throws(() => requestUrl(path), { status: 400 });
});

test("real HTTP proxy forwards all four thread routes byte-for-byte and rejects unsafe paths before upstream", async t => {
  const observed = [];
  const upstream = http.createServer((req, res) => { observed.push(req.url); res.setHeader("content-type", "application/json"); res.end(JSON.stringify({ path: req.url })); });
  upstream.listen(0, "127.0.0.1"); await once(upstream, "listening");
  const proxy = new Proxy({
    getServerInfo: () => ({ localOrigin: "http://127.0.0.1:" + upstream.address().port }),
    issueLocalSession: async () => ({ cookieName: "host_sid", cookieValue: "fixture", expiresAt: new Date(Date.now() + 60000).toISOString() }),
  });
  const server = http.createServer(async (req, res) => {
    try { await proxy.http(req, res, requestUrl(req.url), { actions: false }, "fixture", () => {}); }
    catch (error) { res.writeHead(error.status ?? 500); res.end(error.message); }
  });
  server.listen(0, "127.0.0.1"); await once(server, "listening");
  t.after(async () => {
    proxy.invalidate();
    for (const host of [server, upstream]) { host.closeAllConnections(); await new Promise(resolve => host.close(resolve)); }
  });
  const request = path => new Promise((resolve, reject) => {
    http.get({ host: "127.0.0.1", port: server.address().port, path }, res => {
      let text = ""; res.setEncoding("utf8"); res.on("data", chunk => text += chunk); res.on("end", () => resolve({ status: res.statusCode, text }));
    }).on("error", reject);
  });
  for (const path of accepted) {
    const result = await request(path);
    assert.equal(result.status, 200, path); assert.equal(JSON.parse(result.text).path, path);
    console.log("FORWARD 200 " + path);
  }
  for (const path of rejected) {
    assert.equal((await request(path)).status, 400, path);
    console.log("REJECT 400 " + path);
  }
  assert.deepEqual(observed, accepted);
});
