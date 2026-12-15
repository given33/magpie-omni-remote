import { createHmac, randomUUID } from "node:crypto";
import { homedir } from "node:os";
import { join } from "node:path";
import { WebSocket } from "ws";
import { digest, HttpError, readState, writeState } from "./state.mjs";

const labels = { completed: "任务已完成", error: "任务失败", approval: "等待审批", question: "等待回答", test: "通知测试" };
const validKey = value => typeof value === "string" && /^[\w-]{8,128}$/.test(value);
const invalid = () => { throw new HttpError(400, "Invalid notification settings"); };

function serverURL(value) {
  if (typeof value !== "string" || value.length > 512) invalid();
  if (!value.trim()) return "";
  let url;
  try { url = new URL(value.trim()); } catch { invalid(); }
  if (url.protocol !== "https:" || url.username || url.password || url.search || url.hash ||
      !/^[a-z0-9.-]+$/i.test(url.hostname) || !url.hostname.includes(".") ||
      /^(?:\d+\.){3}\d+$/.test(url.hostname) || /\.(?:local|localhost)$/i.test(url.hostname) ||
      !/^\/[\w/-]*$/.test(url.pathname)) invalid();
  return url.href.replace(/\/+$/, "");
}

function legacy(dir, id) {
  try {
    const rows = new Map(readState(dir, "task-push-devices.json", []));
    const available = [...rows.values()].filter(row => validKey(row?.bark));
    const key = rows.get(id)?.bark ?? (available.length === 1 ? available[0].bark : null);
    if (!validKey(key)) return null;
    const relay = readState(dir, "push-relay.json");
    if (typeof relay?.secret === "string" && relay.secret.length >= 32 && serverURL(relay.url)) return { key, relay };
    return { key };
  } catch { return null; }
}

export class TaskBark {
  constructor(service, { request = fetch, legacyDir = join(homedir(), ".dsh", "mobile-link") } = {}) {
    this.service = service;
    this.request = request;
    this.legacyDir = legacyDir;
    this.rows = new Map(readState(service.dir, "task-bark.json", []));
    this.threads = new Map();
    this.sent = new Set();
    this.tests = new Map();
    this.failed = new Set();
    this.epoch = 0;
  }
  status(id) {
    const row = this.rows.get(id);
    return { enabled: !!row, barkServer: row?.server ?? "", relay: !!row?.legacy,
      legacyAvailable: !row && !!legacy(this.legacyDir, id), listening: this.socket?.readyState === WebSocket.OPEN,
      deliveryFailed: this.failed.has(id) };
  }
  async configure(id, input) {
    if (input.op === "test") {
      if (!this.rows.has(id)) invalid();
      if (Date.now() - (this.tests.get(id) ?? 0) < 30_000) throw new HttpError(429, "Try again later");
      this.tests.set(id, Date.now());
      await this.deliver(id, "test");
    } else if (input.op === "disable") this.remove(id);
    else if (input.op === "save" || input.op === "bark") {
      const server = serverURL(input.barkServer ?? "");
      const key = input.deviceKey ?? input.key ?? "";
      const previous = this.rows.get(id);
      if (key !== "" && !validKey(key)) invalid();
      let row;
      if (key) row = { key, server };
      else if (previous && previous.server === server) row = previous;
      else if (!previous && !server && legacy(this.legacyDir, id)) row = { legacy: true, server: "" };
      else invalid();
      const rows = new Map(this.rows).set(id, row);
      writeState(this.service.dir, "task-bark.json", [...rows]);
      this.rows = rows;
      this.start();
    } else invalid();
    return this.status(id);
  }
  remove(id) {
    if (!this.rows.has(id)) return;
    const rows = new Map(this.rows);
    rows.delete(id);
    writeState(this.service.dir, "task-bark.json", [...rows]);
    this.rows = rows;
    this.tests.delete(id);
    this.failed.delete(id);
    if (!rows.size) this.stop();
  }
  async deliver(id, kind) {
    const row = this.rows.get(id);
    if (!row || !this.service.devices.all().some(device => device.id === id)) throw new HttpError(401, "Device unavailable");
    const config = row.legacy ? legacy(this.legacyDir, id) : row;
    if (!validKey(config?.key)) throw new HttpError(503, "Notification settings unavailable");
    const title = `T3 Code · ${labels[kind]}`;
    const detail = "请打开 T3 Code 查看。";
    const headers = { "content-type": "application/json" };
    const relay = config.relay;
    const target = relay ? serverURL(relay.url) : `${serverURL(config.server ?? "") || "https://api.day.app"}/push`;
    const body = JSON.stringify(relay ? {
      desktopId: this.service.ident.id, eventId: randomUUID(), method: "bark", token: config.key,
      kind: ["question", "approval"].includes(kind) ? "blocked" : kind, title,
      state: { sessionId: "t3", phase: kind, turn: 0, step: 0, label: title, detail, updatedAt: Date.now(), terminal: kind !== "test" },
    } : { device_key: config.key, title, body: detail, group: "T3 Code" });
    if (relay) {
      const time = String(Date.now()), nonce = randomUUID();
      headers["x-dsh-time"] = time;
      headers["x-dsh-nonce"] = nonce;
      headers["x-dsh-signature"] = createHmac("sha256", relay.secret).update(`${time}.${nonce}.${body}`).digest("hex");
    }
    try {
      const response = await this.request(target, { method: "POST", headers, body, redirect: "error", signal: AbortSignal.timeout(9000) });
      if (!response.ok || (!relay && (await response.json()).code !== 200)) throw Error();
      this.failed.delete(id);
    } catch {
      this.failed.add(id);
      throw new HttpError(502, "Notification delivery failed");
    }
  }
  async observe(event) {
    if (event.kind === "snapshot") {
      const old = this.threads;
      this.threads = new Map();
      for (const thread of event.snapshot.threads) await this.update(thread.id, thread, !old.has(thread.id), old.get(thread.id));
    } else if (event.kind === "thread.removed") this.threads.delete(event.threadId);
    else if (event.kind === "thread.updated") await this.update(event.thread.id, event.thread);
    else if (event.kind === "thread.patched") await this.update(event.threadId, event.patch);
  }
  async update(id, patch, seed = false, previous = this.threads.get(id)) {
    const state = { ...previous };
    for (const name of ["latestRunId", "activeRunId", "status", "pendingRuntimeRequest"]) {
      if (Object.hasOwn(patch, name)) state[name] = patch[name];
    }
    this.threads.set(id, state);
    const pending = state.pendingRuntimeRequest;
    const kind = pending?.blocking !== false && pending?.id ? (pending.kind === "user_input" ? "question" : "approval") :
      state.status === "completed" ? "completed" : state.status === "failed" ? "error" : null;
    const run = state.latestRunId ?? state.activeRunId;
    if (!kind || !run || !id) return;
    const event = digest(JSON.stringify([id, run, kind, pending?.id]));
    if (this.sent.has(event)) return;
    this.sent.add(event);
    if (this.sent.size > 4096) this.sent.delete(this.sent.values().next().value);
    if (seed) return;
    await Promise.allSettled([...this.rows.keys()].map(device => this.deliver(device, kind)));
  }
  start() {
    if (!this.service.server || !this.service.cfg.actions || !this.rows.size || this.connecting || this.socket || this.timer) return;
    this.connecting = true;
    const epoch = this.epoch;
    const retry = () => {
      if (this.epoch !== epoch) return;
      this.connecting = false;
      this.socket = null;
      clearInterval(this.heartbeat);
      this.timer = setTimeout(() => { this.timer = null; this.start(); }, 5000).unref();
    };
    void (async () => {
      const origin = this.service.proxy.origin();
      const session = await this.service.proxy.session(false);
      if (this.epoch !== epoch) return;
      const url = new URL("/ws?orchestrationProtocol=2", origin);
      url.protocol = "ws:";
      const socket = new WebSocket(url, { headers: { cookie: session.cookie, origin: origin.origin },
        handshakeTimeout: 5000, perMessageDeflate: false, maxPayload: 32 << 20 });
      this.socket = socket;
      this.connecting = false;
      socket.once("close", retry);
      socket.on("error", () => socket.terminate());
      socket.once("open", () => {
        socket.send(JSON.stringify({ _tag: "Request", id: "1", tag: "orchestration.subscribeShell", payload: { omitOlderSettled: true }, headers: [] }));
        let alive = true;
        socket.on("pong", () => { alive = true; });
        this.heartbeat = setInterval(() => {
          if (!alive) return socket.terminate();
          alive = false;
          socket.ping();
        }, 20_000).unref();
      });
      let queue = Promise.resolve();
      socket.on("message", bytes => {
        queue = queue.then(async () => {
          for (const frame of [JSON.parse(bytes)].flat()) {
            if (this.epoch !== epoch || socket !== this.socket) return;
            if (frame._tag === "Ping") { socket.send(JSON.stringify({ _tag: "Pong" })); continue; }
            if (frame._tag !== "Chunk" || String(frame.requestId) !== "1") return socket.terminate();
            for (const event of frame.values) await this.observe(event);
            socket.send(JSON.stringify({ _tag: "Ack", requestId: "1" }));
          }
        }).catch(() => socket.terminate());
      });
    })().catch(retry);
  }
  stop() {
    this.epoch++;
    clearInterval(this.heartbeat);
    clearTimeout(this.timer);
    this.timer = null;
    this.connecting = false;
    this.socket?.terminate();
    this.socket = null;
    this.threads.clear();
  }
}
