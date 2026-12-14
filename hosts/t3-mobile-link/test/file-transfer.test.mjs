import test from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import https from "node:https";
import { once } from "node:events";
import { LinkServer } from "../lib/link-server.mjs";
import { pinnedAgent } from "../lib/pinned.mjs";
import { temp, port, mobile } from "./helpers.mjs";

async function fixture(context, actions, handler) {
  const home = temp();
  const upstream = http.createServer(handler);
  upstream.listen(0, "127.0.0.1");
  await once(upstream, "listening");
  const endpoint = await port();
  const service = new LinkServer({
    stateDir: home.dir,
    getServerInfo: () => ({ localOrigin: `http://127.0.0.1:${upstream.address().port}` }),
    issueLocalSession: async () => ({ cookieName: "fixture", cookieValue: "local" }),
  }, { enabled: true, actions, host: "127.0.0.1", port: endpoint });
  await service.start();
  const pin = service.ident.fingerprint;
  const headers = { authorization: "Bearer " + service.devices.add("Fixture").token };
  const agent = pinnedAgent(pin);
  context.after(async () => {
    agent.destroy();
    await service.stop();
    upstream.closeAllConnections();
    await new Promise(resolve => upstream.close(resolve));
    home.clean();
  });
  return { service, endpoint, pin, headers, agent };
}

test("pinned HEAD and concurrent byte ranges preserve validators, length and permission boundaries", async context => {
  const etag = '"revision"';
  const date = "Tue, 01 Dec 2026 00:00:00 GMT";
  const pending = [];
  const { endpoint, pin, headers } = await fixture(context, false, (request, response) => {
    assert.equal(request.headers.authorization, undefined);
    assert.equal(request.headers["accept-encoding"], "identity");
    const metadata = { etag, "last-modified": date, "accept-ranges": "bytes" };
    if (request.method === "HEAD") return response.writeHead(200, { ...metadata, "content-length": 12 }).end();
    if (request.headers["if-none-match"] === etag && request.headers["if-modified-since"] === date)
      return response.writeHead(304, metadata).end();
    assert.equal(request.headers["if-range"], etag);
    const range = request.headers.range.match(/^bytes=(\d+)-(\d+)$/);
    pending.push(() => response.writeHead(206, { ...metadata, "content-length": 2,
      "content-range": `bytes ${range[1]}-${range[2]}/12` }).end("abcdefghijkl".slice(+range[1], +range[2] + 1)));
    if (pending.length === 6) pending.forEach(reply => reply());
  });
  const path = "/api/assets/fixture/archive.zip";
  const head = await mobile(endpoint, pin, path, { method: "HEAD", headers });
  assert.equal(head.headers["content-length"], "12");
  assert.equal(head.headers["accept-ranges"], "bytes");
  assert.equal(head.headers.etag, etag);
  assert.equal(head.headers["last-modified"], date);
  const parts = await Promise.all(Array.from({ length: 6 }, async (_, index) => {
    const range = `${index * 2}-${index * 2 + 1}`;
    const part = await mobile(endpoint, pin, path, { headers: { ...headers, range: `bytes=${range}`, "if-range": etag } });
    assert.equal(part.status, 206);
    assert.equal(part.headers["content-range"], `bytes ${range}/12`);
    assert.equal(part.headers["content-length"], "2");
    return part.text;
  }));
  assert.equal(parts.join(""), "abcdefghijkl");
  assert.equal((await mobile(endpoint, pin, path, { headers: { ...headers, "if-none-match": etag, "if-modified-since": date } })).status, 304);
  assert.equal((await mobile(endpoint, pin, "/api/attachments/upload/fixture", { method: "POST", headers })).status, 403);
  assert.equal((await mobile(endpoint, pin, path)).status, 401);
});

test("active uploads and downloads outlive the 30 second ordinary route deadline", { timeout: 50_000 }, async context => {
  const block = Buffer.alloc(2 * 1024 ** 2, 45);
  const length = block.length * 32;
  function pump(stream) {
    let sent = 1;
    stream.write(block);
    const interval = setInterval(() => {
      if (++sent === 32) {
        clearInterval(interval);
        stream.end(block);
      } else stream.write(block);
    }, 1000);
    stream.once("close", () => clearInterval(interval));
  }
  const { endpoint, headers, agent, service } = await fixture(context, true, async (request, response) => {
    if (request.url === "/api/projects/slow") return;
    if (request.method === "POST") {
      assert.equal(request.headers["content-length"], String(length));
      let received = 0;
      for await (const data of request) received += data.length;
      assert.equal(received, length);
      return response.writeHead(204).end();
    }
    response.writeHead(200, { "content-length": length });
    pump(response);
  });
  assert.equal(service.server.requestTimeout, 0);
  assert.equal(service.server.headersTimeout, 10_000);
  function send(path, upload = false) {
    return new Promise((resolve, reject) => {
      const request = https.request({ host: "127.0.0.1", port: endpoint, path, agent,
        method: upload ? "POST" : "GET", headers: upload ? { ...headers, "content-length": length } : headers,
      }, response => {
        let received = 0;
        response.on("data", chunk => { received += chunk.length; });
        response.on("error", reject);
        response.on("end", () => resolve([response.statusCode, received]));
      });
      request.on("error", reject);
      if (upload) pump(request);
      else request.end();
    });
  }
  const started = Date.now();
  const [upload, download] = await Promise.all([
    send("/api/attachments/upload/fixture", true), send("/api/assets/fixture/file"),
    assert.rejects(send("/api/projects/slow"), { code: "ECONNRESET" }).then(() => assert.ok(Date.now() - started >= 29_500)),
  ]);
  assert.deepEqual(upload, [204, 0]);
  assert.deepEqual(download, [200, length]);
});
