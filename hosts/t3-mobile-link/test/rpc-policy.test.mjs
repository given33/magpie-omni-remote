import test from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import { once } from "node:events";
import { WebSocketServer } from "ws";
import { LinkServer } from "../lib/link-server.mjs";
import { temp, port, mobile, openWs, deadline } from "./helpers.mjs";

const reads = ["scheduledTasks.subscribe", "server.getUsageSummary", "server.getNpmRelease", "server.getProviderRuntimeModeLimits", "server.getStorageCleanupReport", "server.getDatabaseStorage", "server.getHostResources", "server.getProcessResourceHistory", "server.getResourceTelemetryHistory", "subscribeResourceTelemetry", "workflows.subscribe", "workflows.counts", "workflows.get", "workflows.about", "workflows.getDefinition", "peerLinks.names", "peerLinks.list", "pullRequests.list", "pullRequests.listStats", "pullRequests.filterOptions", "pullRequests.summary", "pullRequests.routing", "pullRequests.routingIdentity", "pullRequests.stack", "pullRequests.linkedThreads", "pullRequests.detail", "pullRequests.preview", "pullRequests.checks", "pullRequests.activity", "pullRequests.reviewGuide", "pullRequests.threadComments", "pullRequests.diffFileContents", "pullRequests.filesViewed", "pullRequests.changeBreakdown", "pullRequests.subscribeRefreshes", "pullRequests.subscribeLinkedThreadRefreshes", "pullRequests.reviewerCandidates", "pullRequests.labelCandidates", "issues.list", "issues.detail", "issues.comments", "issues.templates", "issues.candidates", "issues.linkedThreads", "issueTrackers.list"];
const writes = ["scheduledTasks.upsert", "scheduledTasks.setEnabled", "scheduledTasks.delete", "scheduledTasks.runNow"];
const denied = ["scheduledTasks.rotateWebhookToken", "scheduledTasks.listWebhookDeliveries", "scheduledTasks.getWebhookDelivery", "server.updateSettings", "server.updateProvider", "server.updateServer", "server.signalProcess", "server.runStorageCleanup", "provider.auth.start", "provider.auth.subscribe", "provider.install.start", "secrets.answerRequest", "peerLinks.link", "issueTrackers.connect", "issues.create", "pullRequests.update", "workflows.saveDefinition", "unknown.futureMethod"];
test("RPC/HTTP page audit: exact read methods work with actions on/off, schedule writes require actions, administration stays denied", async t => {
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
    for (const path of ["/api/plugins", "/api/plugin-ext/fixture/panel", "/api/voice/cloud/openai/key", "/api/voice/models/download", "/api/auth/logout", "/api/plugins/install"]) assert.equal((await req(path, "POST")).status, 403, path);
  }
});
