import test from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import { gzipSync } from "node:zlib";
import { once } from "node:events";
import { WebSocketServer } from "ws";
import { LinkServer } from "../lib/link-server.mjs";
import { Proxy } from "../lib/t3-proxy.mjs";
import { temp, port, mobile, openWs, deadline } from "./helpers.mjs";

const reads = ["vcs.refreshStatus","vcs.refreshBranch","vcs.listRefs","review.getBranchCommits","review.getDiffPreview","review.getDiffFileContents","projects.readFile","projects.listIgnoredFiles","projects.searchContents","workspace.taskFolder","workspace.listFolders","filesystem.getMetadata","server.discoverSourceControl","server.reportClientActivity","preview.list","subscribePreviewEvents","subscribeDiscoveredLocalServers","device.list","device.detail","subscribeDeviceState","scheduledTasks.subscribe", "server.getUsageSummary", "server.getNpmRelease", "server.getProviderRuntimeModeLimits", "server.getStorageCleanupReport", "server.getDatabaseStorage", "server.getHostResources", "server.getProcessResourceHistory", "server.getResourceTelemetryHistory", "subscribeResourceTelemetry", "workflows.subscribe", "workflows.counts", "workflows.get", "workflows.about", "workflows.getDefinition", "peerLinks.names", "peerLinks.list", "pullRequests.list", "pullRequests.listStats", "pullRequests.filterOptions", "pullRequests.summary", "pullRequests.routing", "pullRequests.routingIdentity", "pullRequests.stack", "pullRequests.linkedThreads", "pullRequests.detail", "pullRequests.preview", "pullRequests.checks", "pullRequests.activity", "pullRequests.reviewGuide", "pullRequests.threadComments", "pullRequests.diffFileContents", "pullRequests.filesViewed", "pullRequests.changeBreakdown", "pullRequests.subscribeRefreshes", "pullRequests.subscribeLinkedThreadRefreshes", "pullRequests.reviewerCandidates", "pullRequests.labelCandidates", "issues.list", "issues.detail", "issues.comments", "issues.templates", "issues.candidates", "issues.linkedThreads", "issueTrackers.list"];
const writes = ["vcs.switchRef","vcs.createRef","vcs.pull","vcs.init","vcs.createWorktree","vcs.removeWorktree","worktreeSetup.cancel","git.runStackedAction","git.resolvePullRequest","git.preparePullRequestThread","pullRequests.comment","pullRequests.replyToThread","pullRequests.setThreadResolution","pullRequests.setFilesViewed","pullRequests.runAction","pullRequests.generateReviewGuide","pullRequests.invalidate","issues.comment","issues.setState","preview.open","preview.close","preview.resize","scheduledTasks.upsert", "scheduledTasks.setEnabled", "scheduledTasks.delete", "scheduledTasks.runNow"];
const denied = ["scheduledTasks.rotateWebhookToken", "scheduledTasks.listWebhookDeliveries", "scheduledTasks.getWebhookDelivery", "server.updateSettings", "server.updateProvider", "server.updateServer", "server.signalProcess", "server.runStorageCleanup", "provider.auth.start", "provider.auth.subscribe", "provider.install.start", "secrets.answerRequest", "peerLinks.link", "issueTrackers.connect", "issues.create", "pullRequests.update", "workflows.saveDefinition", "unknown.futureMethod"];
reads.push("threadHandoff.options", "peerLinks.threadHistoryPage", "peerLinks.threadItem",
  "peerLinks.subscribeThread", "peerLinks.mirroredCatalog", "peerLinks.mirroredThread");
writes.push("threadHandoff.start", "threadHandoff.cancel", "threadHandoff.adopt");
test("RPC/HTTP page audit: exact read methods work with actions on/off, schedule and handoff writes require actions, administration stays denied", async t => {
  const h = temp(); t.after(h.clean);
  const upstream = http.createServer((req, res) => res.end("{}"));
  const wss = new WebSocketServer({ server: upstream });
  wss.on("connection", ws => ws.on("message", b => ws.send(b)));
  upstream.listen(0, "127.0.0.1"); await once(upstream, "listening");
  t.after(async () => { wss.close(); upstream.closeAllConnections(); await new Promise(r => upstream.close(r)); });
  const p = await port();
  const svc = new LinkServer({ stateDir: h.dir, getServerInfo: () => ({ localOrigin: "http://127.0.0.1:" + upstream.address().port }), issueLocalSession: async () => ({ cookieName: "fixture", cookieValue: "not-a-credential" }) }, { enabled: true, host: "127.0.0.1", port: p });
  await svc.start(); t.after(() => svc.stop());
  const headers = { authorization: "Bearer " + svc.devices.add("Fixture").token };
  const req = (path, method = "GET") => mobile(p, svc.ident.fingerprint, path, { method, headers });
  let id = 0;
  for (const actions of [false, true]) {
    await svc.configure({ actions });
    const ws = openWs(p, svc.ident.fingerprint, headers); await once(ws, "open", deadline());
    try {
      for (const tag of [...reads, ...writes, ...denied]) {
        const msg = { _tag: "Request", id: ++id, tag, payload: {}, headers: [] };
        const pending = once(ws, "message", deadline()); ws.send(JSON.stringify(msg));
        const response = JSON.parse((await pending)[0]);
        if (reads.includes(tag) || (actions && writes.includes(tag))) assert.deepEqual(response, msg, tag);
        else { assert.equal(response.requestId, id, tag); assert.equal(response.exit._tag, "Failure", tag); }
      }
    } finally { const closed = once(ws, "close"); ws.close(); await closed; }
    for (const path of ["/api/voice/status", "/api/voice/models", "/api/voice/cloud/keys", "/api/voice/cloud/openrouter/models"]) {
      assert.equal((await req(path)).status, 200, path);
      assert.equal((await req(path, "POST")).status, 403, path);
    }
    assert.equal((await req("/api/plugins")).status, 403);
    for (const method of ["GET", "HEAD"]) {
      for (const path of ["/api/preview-stream", "/api/preview-stream/download?threadId=thread&tabId=tab"]) {
        assert.equal((await req(path, method)).status, 200);
      }
    }
    assert.equal((await req("/api/preview-stream/upload", "POST")).status, actions ? 200 : 403);
    assert.equal((await req("/api/preview-stream/upload", "DELETE")).status, 403);
    assert.equal((await req("/api/preview-stream-other")).status, 403);
    assert.equal((await req("/api/preview-stream/%2e%2e/plugins")).status, 400);
    for (const path of ["/api/plugins", "/api/plugin-ext/fixture/panel", "/api/voice/cloud/openai/key", "/api/voice/models/download", "/api/auth/logout", "/api/plugins/install"]) assert.equal((await req(path, "POST")).status, 403, path);
  }
});

test("HTTP proxy forwards compressed data, injects identity HTML and reuses upstream sockets", async t => {
  const requests = [];
  const gzip = gzipSync('{"payload":"compressed"}');
  const upstream = http.createServer((req, res) => {
    requests.push({ path: req.url, encoding: req.headers["accept-encoding"], socket: req.socket });
    if (req.url === "/") { res.setHeader("content-type", "text/html"); res.end("<html><head></head><body>fixture</body></html>"); }
    else { res.setHeader("content-type", "application/json"); res.setHeader("content-encoding", "gzip"); res.end(gzip); }
  });
  upstream.listen(0, "127.0.0.1"); await once(upstream, "listening");
  t.after(async () => { upstream.closeAllConnections(); await new Promise(resolve => upstream.close(resolve)); });
  const proxy = new Proxy({ getServerInfo: () => ({ localOrigin: "http://127.0.0.1:" + upstream.address().port }), issueLocalSession: async () => ({ cookieName: "fixture", cookieValue: "not-a-credential" }) }, () => true);
  const server = http.createServer((req, res) => {
    proxy.http(req, res, new URL(req.url, "http://localhost"), { actions: true }, "fixture", () => {}).catch(error => { res.destroy(error); });
  });
  server.listen(0, "127.0.0.1"); await once(server, "listening");
  t.after(async () => { proxy.invalidate(); server.closeAllConnections(); await new Promise(resolve => server.close(resolve)); });
  const request = path => new Promise((resolve, reject) => {
    http.get({ host: "127.0.0.1", port: server.address().port, path, headers: { "accept-encoding": "gzip, deflate" } }, async response => {
      try { const chunks = []; for await (const chunk of response) chunks.push(chunk); resolve({ status: response.statusCode, headers: response.headers, body: Buffer.concat(chunks) }); }
      catch (error) { reject(error); }
    }).on("error", reject);
  });
  for (const path of ["/api/orchestration/threads/a", "/assets/chunk.js", "/attachments/image.png", "/.well-known/t3/environment"]) {
    const response = await request(path);
    assert.equal(response.status, 200); assert.equal(response.headers["content-encoding"], "gzip");
    assert.deepEqual(response.body, gzip);
    assert.equal(requests.at(-1).path, path); assert.equal(requests.at(-1).encoding, "gzip, deflate");
  }
  assert.equal(new Set(requests.map(request => request.socket)).size, 1);
  const before = proxy.agent;
  proxy.invalidate(); assert.equal(proxy.agent, before);
  const html = await request("/env/thread");
  assert.equal(html.status, 200); assert.equal(requests.at(-1).path, "/");
  assert.equal(requests.at(-1).encoding, "identity"); assert.match(html.body.toString(), /fixture/);
  const closed = once(server, "close"); server.close(); await closed;
  assert.ok(Object.values(proxy.agent.freeSockets).flat().every(socket => socket.destroyed));
});
