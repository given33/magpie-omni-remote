import test from "node:test";
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { once } from "node:events";
import { WebSocketServer } from "ws";
import { TaskBark } from "../lib/task-bark.mjs";
import { LinkServer } from "../lib/link-server.mjs";
import { readState, writeState } from "../lib/state.mjs";
import { mobile, port, temp } from "./helpers.mjs";

function fixture(context) {
  const files = temp();
  context.after(files.clean);
  const deliveries = [];
  const service = { dir: files.dir, devices: { all: () => [{ id: "phone" }] }, ident: { id: "desk" } };
  const request = async (url, input) => {
    deliveries.push({ url, input });
    return Response.json({ code: 200 });
  };
  const bark = new TaskBark(service, { request, legacyDir: files.dir });
  return { service, bark, deliveries, request };
}

test("silent initial snapshot, shell patches, repeated events and private notification content", async context => {
  const { bark, deliveries } = fixture(context);
  await bark.configure("phone", { op: "save", deviceKey: randomUUID() });
  const thread = { id: "private-thread", latestRunId: "first", status: "completed", title: "private-title" };
  await bark.observe({ kind: "snapshot", snapshot: { threads: [thread] } });
  await bark.observe({ kind: "thread.updated", thread });
  assert.equal(deliveries.length, 0);
  const patch = fields => bark.observe({ kind: "thread.patched", threadId: thread.id, patch: fields });
  await patch({ latestRunId: "second", status: "running" });
  await patch({ pendingRuntimeRequest: { kind: "permission", id: "private-request" } });
  await patch({ title: "private-answer" });
  await patch({ pendingRuntimeRequest: { kind: "user_input", id: "question" } });
  await patch({ pendingRuntimeRequest: null, status: "completed" });
  await patch({ status: "completed" });
  await patch({ latestRunId: "third", status: "failed" });
  assert.equal(deliveries.length, 4);
  for (const { url, input } of deliveries) {
    assert.equal(url, "https://api.day.app/push");
    assert.equal(input.redirect, "error");
    assert.ok(!input.body.includes("private-"));
  }
  await bark.configure("phone", { op: "disable" });
  await patch({ latestRunId: "fourth", status: "completed" });
  assert.equal(deliveries.length, 4);
});

test("settings are device scoped, validate destinations, refuse key forwarding and sanitize failures", async context => {
  const { bark, deliveries, service, request } = fixture(context);
  const deviceKey = randomUUID();
  const userInfo = new URL("https://example.invalid");
  userInfo.username = "fixture";
  for (const barkServer of ["http://example.invalid", "https://127.0.0.1", "https://example.invalid/?q=1", userInfo.href]) {
    await assert.rejects(bark.configure("phone", { op: "save", deviceKey, barkServer }), { status: 400 });
  }
  const status = await bark.configure("phone", { op: "save", deviceKey, barkServer: "https://example.invalid/bark/" });
  assert.ok(status.enabled && !JSON.stringify(status).includes(deviceKey));
  assert.equal(bark.status("other").enabled, false);
  await assert.rejects(bark.configure("phone", { op: "save", barkServer: "https://changed.invalid" }), { status: 400 });
  await bark.configure("phone", { op: "test" });
  assert.equal(deliveries[0].url, "https://example.invalid/bark/push");
  await assert.rejects(bark.configure("phone", { op: "test" }), { status: 429 });
  const restored = new TaskBark(service, { request, legacyDir: service.dir });
  assert.ok(restored.status("phone").enabled);
  restored.request = async () => Response.json({ code: 400 });
  await assert.rejects(restored.configure("phone", { op: "test" }), { status: 502, message: "Notification delivery failed" });
  assert.ok(restored.status("phone").deliveryFailed);
});

test("explicit legacy opt-in signs relay requests and never modifies old settings", async context => {
  const { bark, service, deliveries } = fixture(context);
  const rows = [["old", { bark: randomUUID() }]];
  writeState(service.dir, "task-push-devices.json", rows);
  writeState(service.dir, "push-relay.json", { url: "https://relay.invalid/push", secret: randomUUID() });
  assert.ok(bark.status("phone").legacyAvailable);
  await bark.configure("phone", { op: "save" });
  await bark.configure("phone", { op: "test" });
  assert.ok(Boolean(deliveries[0].input.headers["x-dsh-signature"]));
  assert.equal(deliveries[0].url, "https://relay.invalid/push");
  await bark.configure("phone", { op: "disable" });
  assert.ok(JSON.stringify(readState(service.dir, "task-push-devices.json")) === JSON.stringify(rows));
});

test("pinned endpoint requires a writable paired device and receives shell events with no mobile socket", { timeout: 10000 }, async context => {
  const files = temp();
  context.after(files.clean);
  const upstream = new WebSocketServer({ host: "127.0.0.1", port: 0 });
  await once(upstream, "listening");
  const localOrigin = `http://127.0.0.1:${upstream.address().port}`;
  const listener = await port();
  const service = new LinkServer({ stateDir: files.dir, getServerInfo: () => ({ localOrigin }),
    issueLocalSession: async options => {
      assert.equal(options.readOnly, true);
      return { cookieName: "fixture", cookieValue: randomUUID() };
    } }, { enabled: true, host: "127.0.0.1", port: listener });
  service.bark.legacyDir = files.dir;
  const sent = Promise.withResolvers();
  service.bark.request = async () => { sent.resolve(); return Response.json({ code: 200 }); };
  await service.start();
  context.after(async () => { await service.stop(); upstream.close(); });
  const paired = service.devices.add("Fixture");
  const headers = { authorization: `Bearer ${paired.token}` };
  const call = (headers, input) => mobile(listener, service.ident.fingerprint, "/mobile/v1/task-notifications",
    { headers, method: input ? "POST" : "GET", body: input });
  assert.equal((await call({})).status, 401);
  assert.equal((await call(headers)).status, 403);
  await service.configure({ actions: true });
  assert.equal((await call(headers)).json().enabled, false);
  const subscribed = Promise.withResolvers();
  upstream.once("connection", socket => socket.once("message", bytes => {
    subscribed.resolve(JSON.parse(bytes).tag);
    socket.send(JSON.stringify({ _tag: "Chunk", requestId: "1", values: [
      { kind: "snapshot", snapshot: { threads: [{ id: "one", latestRunId: "run", status: "running" }] } },
      { kind: "thread.patched", threadId: "one", patch: { status: "completed" } },
    ] }));
  }));
  const configured = await call(headers, { op: "save", deviceKey: randomUUID() });
  assert.equal(configured.status, 200);
  assert.equal(await subscribed.promise, "orchestration.subscribeShell");
  await sent.promise;
  assert.equal((await call(headers, { op: "test" })).status, 200);
  assert.equal((await call(headers, { op: "disable" })).json().enabled, false);
  service.revoke(paired.deviceId);
  assert.equal((await call(headers)).status, 401);
});
