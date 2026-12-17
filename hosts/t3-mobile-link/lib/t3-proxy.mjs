import http from "node:http";
import { pipeline } from "node:stream/promises";
import { WebSocket, WebSocketServer } from "ws";
import { HttpError } from "./state.mjs";
import { injectShell } from "./mobile-shell.mjs";
const read = (method) => method === "GET" || method === "HEAD";
export const transferRoute = (path, method) =>
  (read(method) && path.startsWith("/api/assets/")) ||
  (method === "POST" && path.startsWith("/api/attachments/upload/"));
export const transferIdleMs = 60_000;
const allowedReadHttp = new Set(["/api/voice/status", "/api/voice/models", "/api/voice/cloud/keys", "/api/voice/cloud/openrouter/models"]);
const allowedReadPost = new Set(["/api/pull-requests/diff"]);
const previewSocket = "/api/preview-stream/ws";
function validatePreviewQuery(params) {
  const seen = new Set();
  for (const [key, value] of params) {
    const valid = key === "threadId" || key === "tabId"
      ? value.length <= 4096 && value.trim() && !/[\x00-\x1f\x7f]/.test(value)
      : key === "interactive" || key === "paused" ? ["true", "false"].includes(value)
      : key === "maxWidth" || key === "maxHeight" ? /^[1-9]\d{0,5}$/.test(value)
      : key === "wsTicket" && /^[A-Za-z0-9_-]{32}$/.test(value);
    if (!valid || seen.has(key)) throw new HttpError(400, "Invalid preview socket query");
    seen.add(key);
  }
  if (!seen.has("threadId") || !seen.has("tabId")) throw new HttpError(400, "Missing preview target");
}
function checkHttp(path, method, actions) {
  if (!read(method) && /%(?:5c|2f)/i.test(path)) throw new HttpError(403, "Read-only asset path");
  // Only grant the mobile origin the native UI's data plane. Never forward host
  // administration, OAuth, credential minting, extension panels or alternate tunnels.
  if (path.startsWith("/api/")) {
    if (/^\/api\/preview-stream(?:\/|$)/.test(path)) {
      if (read(method) || (method === "POST" && actions && ["/api/preview-stream", "/api/preview-stream/upload"].includes(path))) return;
      throw new HttpError(403, "Preview request denied");
    }
    if (
      !(read(method) && allowedReadHttp.has(path)) &&
      !/^\/api\/(?:auth\/session$|orchestration(?:\/|$)|projects(?:\/|$)|pull-requests\/diff$|attachments(?:\/|$)|assets(?:\/|$)|voice\/(?:transcribe|post-process)$)/.test(
        path,
      )
    )
      throw new HttpError(403, "Desktop-only endpoint");
    if (!read(method) && !actions && !allowedReadPost.has(path))
      throw new HttpError(403, "Read-only device");
  } else if (
    !read(method) ||
    /^\/(?:oauth|mcp|ws|api|mobile|auth|\.well-known(?!\/t3\/environment$))(?:\/|$)/i.test(
      path,
    )
  )
    throw new HttpError(403, "Desktop-only endpoint");
}
export function requestUrl(raw) {
  if (
    typeof raw !== "string" ||
    !raw.startsWith("/") ||
    raw.startsWith("//") ||
    /[\\#\x00-\x20]/.test(raw)
  )
    throw new HttpError(400, "Invalid path");
  const path = raw.split("?")[0];
  const threadRoute = /^\/api\/orchestration\/threads\/([^/]+)(?:\/(?:transcript|bounded|history))?$/.exec(path);
  if (threadRoute) {
    // T3 delegated IDs contain encoded colons before the router encodes the ID.
    // Grant this exception only to one segment of the four audited GET routes.
    const segment = threadRoute[1];
    if (/%(?:2f|5c|00|2e)|%25(?:2f|5c|00|2e|25)/i.test(segment))
      throw new HttpError(400, "Noncanonical path");
    let decoded;
    try { decoded = decodeURIComponent(segment); }
    catch { throw new HttpError(400, "Invalid path"); }
    if (!decoded || decoded === "." || decoded === ".." || /[/\\?#\x00-\x1f\x7f]/.test(decoded))
      throw new HttpError(400, "Noncanonical path");
    if (decoded.includes("%")) {
      // Validate the remaining escape layer without changing bytes sent upstream.
      // Malformed escapes and another percent layer must never reach the router.
      let safe = true;
      try { decodeURIComponent(decoded); } catch { safe = false; }
      for (const escape of decoded.matchAll(/%([\da-f]{2})/gi)) {
        if (/[/\\.?#%\x00-\x1f\x7f]/.test(String.fromCharCode(parseInt(escape[1], 16)))) safe = false;
      }
      if (!safe) throw new HttpError(400, "Noncanonical path");
    }
  } else if (/^\/api\/assets\/(?:[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)?\/)?[a-z](?:%3a|:)%(?:5c|2f)[^/]+$/i.test(path) && path.startsWith("/api/assets/")) {
    let drivePath;
    try { drivePath = decodeURIComponent(path.slice(path.lastIndexOf("/") + 1)); }
    catch { throw new HttpError(400, "Invalid asset path"); }
    const segments = drivePath.slice(3).split(/[/\\]/);
    if (/%(?:25|2e)/i.test(path) || segments.some(segment => !segment || /[.: ]$|[:?#\x00-\x1f\x7f]/.test(segment)))
      throw new HttpError(400, "Noncanonical asset path");
  } else {
    if (/%(?:2f|5c|25|00|2e)|(?:^|\/)\.{1,2}(?:\/|$)|\/\//i.test(path))
      throw new HttpError(400, "Noncanonical path");
    let decoded;
    try { decoded = decodeURIComponent(path); }
    catch { throw new HttpError(400, "Invalid path"); }
    // Keep the existing canonical policy for every other endpoint unchanged.
    if (
      path !== decoded &&
      (!/^\/(?:assets|api\/assets|(?:api\/)?attachments)\//.test(path) ||
        /[?#\x00-\x1f]/.test(decoded))
    ) throw new HttpError(400, "Noncanonical path");
  }
  return new URL(raw, "http://localhost");
}
export function checkOrigin(req) {
  if (
    (req.headers.origin &&
      req.headers.origin !== `https://${req.headers.host}`) ||
    req.headers["sec-fetch-site"] === "cross-site"
  )
    throw new HttpError(403, "Foreign origin");
}
// A deep link is a client-side SPA route, not an arbitrary loopback URL. Serve
// the host index for these paths. Only known data/static namespaces are sent as-is.
function upstreamPath(url) {
  if (
    url.pathname === "/" ||
    /^\/(?:api|assets|attachments)\//.test(url.pathname) ||
    url.pathname === "/.well-known/t3/environment" ||
    /^\/(?:index\.html|manifest\.webmanifest|third-party-licenses\.json|favicon(?:-[\dx]+)?\.(?:ico|png)|(?:apple-touch-icon|icon-[\dx]+)\.png)$/.test(
      url.pathname,
    )
  )
    return url.pathname + url.search;
  return "/";
}
const passHeaders = [
  "accept",
  "accept-language",
  "content-type",
  "content-length",
  "cf-ray",
  "range",
  "if-range",
  "if-none-match",
  "if-modified-since",
  "x-t3-orchestration-protocol",
];
const replyHeaders = [
  "content-type",
  "content-length",
  "etag",
  "last-modified",
  "content-range",
  "accept-ranges",
  "content-disposition",
  "content-security-policy",
  "x-content-type-options",
  "x-frame-options",
  "content-encoding",
];
function cacheControl(req, url, response) {
  const headers = response.headers;
  const type = (headers["content-type"] ?? "").split(";")[0].trim().toLowerCase();
  if (!read(req.method) || response.statusCode !== 200 || req.headers.range || headers["content-range"] ||
      headers["set-cookie"] || headers["set-cookie2"] || headers["www-authenticate"] || headers["authentication-info"] ||
      /(?:no-store|no-cache|max-age\s*=\s*0\b)/i.test(headers["cache-control"] ?? "") ||
      /(?:^|,)\s*(?:\*|cookie|authorization)\s*(?:,|$)/i.test(headers.vary ?? "") ||
      [...url.searchParams.keys()].some(key => /^(?:token|access_token|authorization|cookie|dpop|bearer|wsTicket)$/i.test(key)))
    return "no-store";
  const image = /^image\/[a-z0-9.+-]+$/.test(type) && !/html|json/.test(type);
  if (url.pathname.startsWith("/assets/") && (image || /^(?:text\/(?:css|javascript)|application\/(?:javascript|font-woff)|font\/[\w-]+)$/.test(type)))
    return "private, max-age=3600";
  const length = Number(headers["content-length"]);
  if (req.method === "GET" && image && /^(?:W\/)?"[^"\x00-\x20\x7f]*"$/.test(headers.etag ?? "") &&
      /^\/(?:api\/assets|(?:api\/)?attachments)\/[^/]+/.test(url.pathname) && !url.pathname.startsWith("/api/attachments/upload/") &&
      !url.pathname.endsWith("/") && (!headers["content-length"] || (length > 0 && length <= 32 * 1024 * 1024)))
    return "private, max-age=3600";
  return "no-store";
}
const controls = new Set(["Ping", "Ack", "Interrupt", "Eof"]);
// Forward RPC bytes unmodified when allowed. Keep desktop administration out of
// the writable session and deny new methods until explicitly reviewed.
const readRpc = new Set([
  "vcs.refreshStatus",
  "vcs.refreshBranch",
  "vcs.listRefs",
  "review.getBranchCommits",
  "review.getDiffPreview",
  "review.getDiffFileContents",
  "projects.readFile",
  "projects.listIgnoredFiles",
  "projects.searchContents",
  "workspace.taskFolder",
  "workspace.listFolders",
  "filesystem.getMetadata",
  "server.discoverSourceControl",
  "server.reportClientActivity",
  "preview.list",
  "subscribePreviewEvents",
  "subscribeDiscoveredLocalServers",
  "device.list",
  "device.detail",
  "subscribeDeviceState",
  "orchestration.getTurnDiff",
  "orchestration.getFullThreadDiff",
  "orchestration.searchThreads",
  "orchestration.searchThread",
  "orchestration.searchThreadStream",
  "orchestration.getArchivedShellSnapshot",
  "orchestration.getThreadFamily",
  "orchestration.getThreadTitles",
  "orchestration.getThreadLinkMetadata",
  "orchestration.getWorktreeThreadIds",
  "orchestration.getOlderSettledThreads",
  "orchestration.getThreadProjection",
  "orchestration.getWorkflowScript",
  "orchestration.getNativeChildWork",
  "orchestration.getTurnItem",
  "orchestration.subscribeShell",
  "orchestration.subscribeThread",
  "orchestration.subscribeCommandOutput",
  "orchestration.subscribePromptSuggestion",
  "server.getConfig",
  "server.getSettings",
  "server.probe",
  "subscribeServerConfig",
  "subscribeServerLifecycle",
  "projects.listEntries",
  "projects.searchEntries",
  "subscribeVcsStatus",
  "subscribeVcsBranch",
  "scheduledTasks.subscribe",
  "server.getNpmRelease",
  "server.getProviderRuntimeModeLimits",
  "server.getStorageCleanupReport",
  "server.getDatabaseStorage",
  "server.getUsageSummary",
  "server.getHostResources",
  "server.getProcessResourceHistory",
  "server.getResourceTelemetryHistory",
  "subscribeResourceTelemetry",
  "workflows.subscribe",
  "workflows.counts",
  "workflows.get",
  "workflows.about",
  "workflows.getDefinition",
  "peerLinks.names",
  "peerLinks.list",
  "peerLinks.mirroredCatalog",
  "peerLinks.mirroredThread",
  "peerLinks.subscribeThread",
  "peerLinks.threadItem",
  "peerLinks.threadHistoryPage",
  "threadHandoff.options",
  "pullRequests.list",
  "pullRequests.listStats",
  "pullRequests.filterOptions",
  "pullRequests.summary",
  "pullRequests.routing",
  "pullRequests.routingIdentity",
  "pullRequests.stack",
  "pullRequests.linkedThreads",
  "pullRequests.detail",
  "pullRequests.preview",
  "pullRequests.checks",
  "pullRequests.activity",
  "pullRequests.reviewGuide",
  "pullRequests.threadComments",
  "pullRequests.diffFileContents",
  "pullRequests.filesViewed",
  "pullRequests.changeBreakdown",
  "pullRequests.subscribeRefreshes",
  "pullRequests.subscribeLinkedThreadRefreshes",
  "pullRequests.reviewerCandidates",
  "pullRequests.labelCandidates",
  "issues.list",
  "issues.detail",
  "issues.comments",
  "issues.templates",
  "issues.candidates",
  "issues.linkedThreads",
  "issueTrackers.list",
]);
const writeRpc = new Set([
  "threadHandoff.start",
  "threadHandoff.cancel",
  "threadHandoff.adopt",
  "vcs.switchRef",
  "vcs.createRef",
  "vcs.pull",
  "vcs.init",
  "vcs.createWorktree",
  "vcs.removeWorktree",
  "worktreeSetup.cancel",
  "git.runStackedAction",
  "git.resolvePullRequest",
  "git.preparePullRequestThread",
  "pullRequests.comment",
  "pullRequests.replyToThread",
  "pullRequests.setThreadResolution",
  "pullRequests.setFilesViewed",
  "pullRequests.runAction",
  "pullRequests.generateReviewGuide",
  "pullRequests.invalidate",
  "issues.comment",
  "issues.setState",
  "preview.open",
  "preview.close",
  "preview.resize",
  "scheduledTasks.upsert",
  "scheduledTasks.setEnabled",
  "scheduledTasks.delete",
  "scheduledTasks.runNow",

  "orchestration.dispatchCommand",
  "orchestration.launchThread",
  "orchestration.forceStopThread",
  "orchestration.stopWorkflow",
  "assets.createUrl",
  "assets.persistChatAttachments",
  "attachments.createUploadUrl",
  "attachments.delete",
  "projects.ensureScratch",
  "projects.createNew",
  "projects.createFromThread",
  "projects.mutate",
]);
const terminalRpc = new Set([
  "terminal.open",
  "terminal.attach",
  "terminal.observe",
  "terminal.write",
  "terminal.resize",
  "terminal.clear",
  "terminal.close",
  "subscribeTerminalMetadata",
]);
function permitted(method, cfg) {
  return (
    readRpc.has(method) ||
    (cfg.actions &&
      (writeRpc.has(method) || (cfg.terminal && terminalRpc.has(method))))
  );
}
function forwardRpc(bytes, binary, from, to, cfg, mayWrite) {
  const value = JSON.parse(bytes.toString("utf8")),
    batch = Array.isArray(value),
    messages = batch ? value : [value];
  const ok = [];
  for (const msg of messages) {
    if (
      controls.has(msg?._tag) ||
      (msg?._tag === "Request" &&
        permitted(msg.tag, cfg) &&
        (readRpc.has(msg.tag) ||
          mayWrite(msg.payload?.command?.threadId ?? msg.payload?.threadId)))
    )
      ok.push(msg);
    else if (
      msg?._tag === "Request" &&
      (typeof msg.id === "number" || typeof msg.id === "string")
    ) {
      from.send(
        JSON.stringify({
          _tag: "Exit",
          requestId: msg.id,
          exit: {
            _tag: "Failure",
            cause: [{ _tag: "Die", defect: "Mobile permission denied" }],
          },
        }),
      );
    } else throw Error("Unsupported RPC envelope");
  }
  if (ok.length)
    to.send(
      ok.length === messages.length
        ? bytes
        : JSON.stringify(batch ? ok : ok[0]),
      { binary },
    );
}
export class Proxy {
  constructor(ctx, mayWrite = () => true) {
    this.mayWrite = mayWrite;
    this.ctx = ctx;
    this.epoch = 0;
    this.links = new Set();
    this.agent = new http.Agent({ keepAlive: true, maxSockets: 128, maxFreeSockets: 24, timeout: transferIdleMs });
    this.servers = new WeakSet();
    this.wss = new WebSocketServer({
      noServer: true,
      clientTracking: false,
      perMessageDeflate: false,
      maxPayload: 8 << 20,
    });
  }
  invalidate(id) {
    if (!id) {
      this.epoch++;
      this.cached = null;
      this.pending = null;
    }
    for (const entry of this.links) if (!id || id === entry.id) entry.abort();
  }
  async session(actions) {
    if (
      this.cached?.actions === actions &&
      this.cached.until > Date.now() + 30000
    )
      return this.cached;
    if (this.pending?.actions === actions) return this.pending.task;
    const epoch = this.epoch;
    const entry = { actions };
    this.pending = entry;
    entry.task = (async () => {
      const s = await this.ctx.issueLocalSession({
        label: "t3-mobile-link",
        readOnly: !actions,
      });
      if (!s || epoch !== this.epoch)
        throw new HttpError(503, "Host session unavailable");
      const until = s.expiresAt ? Date.parse(s.expiresAt) : Date.now() + 300000;
      if (!Number.isFinite(until) || until <= Date.now())
        throw new HttpError(503, "Invalid host session expiry");
      return (this.cached = {
        cookie: `${s.cookieName}=${s.cookieValue}`,
        until,
        actions,
      });
    })().finally(() => {
      if (this.pending === entry) this.pending = null;
    });
    return entry.task;
  }
  origin() {
    const u = new URL(this.ctx.getServerInfo().localOrigin);
    if (
      u.protocol !== "http:" ||
      !["localhost", "127.0.0.1", "[::1]"].includes(u.hostname)
    )
      throw new HttpError(503, "Expected a loopback host");
    return u;
  }
  async descriptor() {
    // Native clients check identity before presenting a saved device credential.
    // This one public route never obtains or forwards an administrative session.
    const response = await fetch(new URL("/.well-known/t3/environment", this.origin()), {
      headers: { accept: "application/json" },
      redirect: "error",
      signal: AbortSignal.timeout(3000),
    });
    if (!response.ok) throw new HttpError(502, "Host descriptor unavailable");
    const value = await response.json();
    if (value?.environmentId !== this.ctx.getServerInfo().environmentId)
      throw new HttpError(502, "Host descriptor identity mismatch");
    return Object.fromEntries(
      ["environmentId", "label", "platform", "serverVersion", "orchestrationProtocolVersion",
        "databaseMigration", "capabilities"]
        .filter((key) => value[key] !== undefined)
        .map((key) => [key, value[key]]),
    );
  }
  async healthy(actions) {
    try {
      const { cookie } = await this.session(actions);
      const r = await fetch(new URL("/api/auth/session", this.origin()), {
        headers: { cookie },
        redirect: "error",
        signal: AbortSignal.timeout(3000),
      });
      return r.ok && (await r.json()).authenticated === true;
    } catch {
      return false;
    }
  }
  async http(req, res, url, cfg, id, valid) {
    checkHttp(url.pathname, req.method, cfg.actions);
    if (
      !read(req.method) &&
      !allowedReadPost.has(url.pathname) &&
      !this.mayWrite()
    )
      throw new HttpError(409, "Source fenced");
    const { cookie } = await this.session(cfg.actions);
    valid();
    if (req.aborted || res.destroyed) return;
    const transfer = transferRoute(url.pathname, req.method);
    const server = req.socket.server;
    if (server && !this.servers.has(server)) {
      this.servers.add(server);
      server.once("close", () => this.agent.destroy());
    }
    const documentRoute = !/^\/(?:api|assets|attachments|\.well-known)(?:\/|$)/.test(url.pathname);
    const origin = this.origin(),
      headers = {
        host: origin.host,
        origin: origin.origin,
        cookie,
        "accept-encoding": documentRoute || transfer ? "identity" : (req.headers["accept-encoding"] ?? "identity"),
      };
    for (const key of passHeaders)
      if (req.headers[key] !== undefined) headers[key] = req.headers[key];
    const upstream = http.request(origin, {
      agent: this.agent,
      path: upstreamPath(url),
      method: req.method,
      headers,
      timeout: transfer ? transferIdleMs : 30_000,
    });
    const link = {
      id,
      abort: () => {
        upstream.destroy();
        res.destroy();
      },
    };
    this.links.add(link);
    req.once("aborted", link.abort);
    req.once("error", link.abort);
    res.once("close", () => {
      this.links.delete(link);
      req.off("aborted", link.abort);
      req.off("error", link.abort);
      if (!res.writableFinished) upstream.destroy();
    });
    upstream.on("timeout", () => upstream.destroy(Error("Host timed out")));
    const result = new Promise((resolve, reject) =>
      upstream.once("response", resolve).once("error", reject),
    );
    req.pipe(upstream);
    const response = await result;
    try {
      if (response.statusCode >= 300 && response.statusCode < 400 && response.statusCode !== 304)
        throw new HttpError(502, "Upstream redirect refused");
      const h = {
        "cache-control": cacheControl(req, url, response),
        "referrer-policy": "no-referrer",
      };
      for (const k of replyHeaders)
        if (response.headers[k]) h[k] = response.headers[k];
      if (documentRoute && /^text\/html\b/i.test(h["content-type"] ?? "")) {
        delete h["content-length"];
        delete h.etag;
        delete h["last-modified"];
      }
      // Assets/attachments may be untrusted HTML: never install a native bridge there.
      const doc =
        read(req.method) &&
        req.method !== "HEAD" &&
        /^text\/html\b/i.test(h["content-type"] ?? "") &&
        !/^\/(?:api|assets|attachments|\.well-known)(?:\/|$)/.test(
          url.pathname,
        ) &&
        response.statusCode === 200;
      if (doc) {
        if (h["content-encoding"] && h["content-encoding"] !== "identity")
          throw new HttpError(502, "Expected identity encoding");
        const chunks = [];
        let n = 0;
        for await (const chunk of response) {
          if ((n += chunk.length) > 4 << 20)
            throw new HttpError(502, "Document too large");
          chunks.push(chunk);
        }
        res.writeHead(response.statusCode, h);
        res.end(injectShell(Buffer.concat(chunks).toString("utf8")));
      } else {
        res.writeHead(response.statusCode, h);
        await pipeline(response, res);
      }
    } finally {
      response.destroy();
    }
  }
  async upgrade(req, socket, head, url, cfg, id, valid) {
    const preview = url.pathname === previewSocket;
    const voice = url.pathname === "/ws/voice";
    if (!preview && !voice && url.pathname !== "/ws") throw new HttpError(404, "Unknown socket");
    if (voice && (!cfg.actions || !url.searchParams.has("wsTicket"))) throw new HttpError(403, "Voice denied");
    if (preview) {
      validatePreviewQuery(url.searchParams);
      if (!cfg.actions || !this.mayWrite(url.searchParams.get("threadId"))) url.searchParams.set("interactive", "false");
    }
    const session = await this.session(cfg.actions);
    valid();
    url.searchParams.delete("wsTicket");
    url.searchParams.delete("dpop");
    const origin = this.origin();
    const dest = new URL(url.pathname + url.search, origin);
    dest.protocol = "ws:";
    const protocols = req.headers["sec-websocket-protocol"]
      ?.split(",")
      .map((x) => x.trim());
    const upstream = new WebSocket(dest, protocols, {
      headers: { cookie: session.cookie, origin: origin.origin,
        ...(req.headers["cf-ray"] !== undefined ? { "cf-ray": req.headers["cf-ray"] } : {}) },
      perMessageDeflate: false,
      handshakeTimeout: 5000,
      maxPayload: 16 << 20,
    });
    let client, timer;
    const abort = () => {
      upstream.terminate();
      client?.terminate();
      socket.destroy();
    };
    const link = { id, abort };
    this.links.add(link);
    socket.on("error", abort);
    socket.once("close", () => {
      this.links.delete(link);
      clearInterval(timer);
      upstream.terminate();
    });
    upstream.on("error", () => {
      if (!client && !socket.destroyed)
        socket.end("HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\n\r\n");
      else client?.terminate();
    });
    upstream.on("close", (code, reason) => {
      if (!client) socket.end();
      else if (preview && code >= 4000 && code < 5000) client.close(code, reason);
      else client.close(1001, "Host disconnected");
    });
    upstream.once("open", () => {
      try {
        valid();
        // Only advertise the subprotocol selected by the real host.
        if (upstream.protocol)
          req.headers["sec-websocket-protocol"] = upstream.protocol;
        else delete req.headers["sec-websocket-protocol"];
        this.wss.handleUpgrade(req, socket, head, (ws) => {
          client = ws;
          ws.on("error", abort);
          timer = setInterval(() => {
            try {
              valid();
              if (Date.now() >= session.until) abort();
            } catch {
              abort();
            }
          }, 5000);
          timer.unref();
          ws.on("message", (data, binary) => {
            try {
              valid();
              if (Date.now() >= session.until) throw Error();
              if (upstream.bufferedAmount > 16 << 20) throw Error();
              if (preview || voice) {
                if (preview && (!cfg.actions || !this.mayWrite(url.searchParams.get("threadId")))) {
                  if (binary || data.length > 1024 || !["ack", "pause", "resume", "frameCap"].includes(JSON.parse(data).type)) throw Error();
                }
                upstream.send(data, { binary });
              } else forwardRpc(data, binary, ws, upstream, cfg, this.mayWrite);
            } catch {
              ws.close(1008, "Mobile policy");
            }
          });
          upstream.on("message", (data, binary) => {
            if (ws.readyState !== WebSocket.OPEN) return;
            if (ws.bufferedAmount > 16 << 20) abort();
            else ws.send(data, { binary });
          });
        });
      } catch {
        abort();
      }
    });
  }
}
