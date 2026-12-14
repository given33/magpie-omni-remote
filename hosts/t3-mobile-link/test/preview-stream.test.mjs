import test from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import { once } from "node:events";
import { WebSocket, WebSocketServer } from "ws";
import { LinkServer } from "../lib/link-server.mjs";
import { pinnedAgent } from "../lib/pinned.mjs";
import { temp, port, mobile, deadline } from "./helpers.mjs";

const preview = "/api/preview-stream/ws?threadId=thread%3A1&tabId=tab&maxWidth=640&maxHeight=480&paused=false";

async function fixture(context, actions) {
  const home = temp();
  context.after(home.clean);
  const upstream = http.createServer();
  const sockets = new WebSocketServer({ server: upstream });
  const upgrades = [];
  sockets.on("connection", (socket, request) => {
    upgrades.push(request);
    socket.on("message", (data, binary) => socket.send(data, { binary }));
  });
  upstream.listen(0, "127.0.0.1");
  await once(upstream, "listening");
  const endpoint = await port();
  const service = new LinkServer({
    stateDir: home.dir,
    getServerInfo: () => ({ localOrigin: `http://127.0.0.1:${upstream.address().port}` }),
    issueLocalSession: async ({ readOnly }) => {
      assert.equal(readOnly, !actions);
      return { cookieName: "fixture", cookieValue: "local-only" };
    },
  }, { enabled: true, actions, host: "127.0.0.1", port: endpoint });
  await service.start();
  context.after(async () => {
    await service.stop();
    for (const socket of sockets.clients) socket.terminate();
    sockets.close();
    await new Promise(resolve => upstream.close(resolve));
  });
  const device = service.devices.add("Fixture");
  const pin = service.ident.fingerprint;
  const headers = { authorization: "Bearer " + device.token };
  const post = path => mobile(endpoint, pin, path, { method: "POST", headers });
  async function ticket(use) {
    const response = await post("/api/auth/websocket-ticket" + use);
    assert.equal(response.status, 200);
    return response.json().ticket;
  }
  async function connect(path, value) {
    const agent = pinnedAgent(pin);
    const query = value ? `${path.includes("?") ? "&" : "?"}wsTicket=${value}` : "";
    const socket = new WebSocket(`wss://127.0.0.1:${endpoint}${path}${query}`, {
      agent, headers: value ? {} : headers, handshakeTimeout: 5000,
    });
    socket.once("close", () => agent.destroy());
    await once(socket, "open", deadline());
    return socket;
  }
  return { service, device, upgrades, post, ticket, connect };
}

test("media and RPC tickets are bounded separately, path scoped, one-use and revoked together", async context => {
  const { service, device, post, ticket, connect } = await fixture(context, true);
  const rpc = await ticket("");
  const media = [];
  for (let index = 0; index < 9; index++) media.push(await ticket("/media"));
  await assert.rejects(connect(preview, media[0]), /401/);
  await assert.rejects(connect(preview, rpc), /401/);
  await assert.rejects(connect("/ws/voice", rpc), /401/);
  await assert.rejects(connect("/ws", media[1]), /401/);
  await assert.rejects(connect("/ws/other", media[1]), /401/);
  (await connect("/ws", rpc)).close();
  (await connect(preview, media[1])).close();
  await assert.rejects(connect(preview, media[1]), /401/);
  await assert.rejects(connect("/ws", rpc), /401/);
  const pending = [];
  for (let index = 0; index < 9; index++) pending.push(await ticket("/rpc"));
  await assert.rejects(connect("/ws", pending[0]), /401/);
  (await connect("/ws/voice", media[2])).close();
  const buckets = service.tickets.get(device.deviceId);
  buckets.media.set(media[3], Date.now() - 1);
  await assert.rejects(connect(preview, media[3]), /401/);
  assert.equal((await post("/mobile/v1/unpair")).status, 200);
  assert.equal(service.tickets.has(device.deviceId), false);
  await assert.rejects(connect(preview, media[4]), /401/);
  await assert.rejects(connect("/ws", pending[1]), /401/);
});

test("preview preserves binary and text framing and rejects noncanonical or unapproved upgrades", async context => {
  const { upgrades, ticket, connect } = await fixture(context, true);
  for (const path of ["/api/preview-stream/ws", preview + "&token=x", preview + "&tabId=other",
    preview + "&interactive=1", preview + "&maxWidth=-10", "/api/preview-stream/%2ews?threadId=t&tabId=a"]) {
    await assert.rejects(connect(path), /400/);
  }
  await assert.rejects(connect("/api/preview-stream/ws/extra"), /404/);
  assert.equal(upgrades.length, 0);
  const socket = await connect(preview, await ticket("/media"));
  assert.equal(upgrades[0].url, preview);
  assert.equal(upgrades[0].headers.authorization, undefined);
  assert.equal(upgrades[0].headers.cookie, "fixture=local-only");
  for (const frame of [Buffer.from([255, 216, 128, 0, 255, 217]), JSON.stringify({ type: "takeControl" })]) {
    const result = once(socket, "message", deadline());
    socket.send(frame);
    const [bytes, binary] = await result;
    assert.equal(binary, Buffer.isBuffer(frame));
    assert.deepEqual(bytes, Buffer.from(frame));
  }
  const closed = once(socket, "close", deadline());
  socket.close();
  await closed;
});

test("read-only viewers can acknowledge frames but cannot operate a preview", async context => {
  const { upgrades, connect, ticket } = await fixture(context, false);
  const socket = await connect(preview + "&interactive=true", await ticket("/media"));
  assert.equal(upgrades[0].url, preview + "&interactive=false");
  const result = once(socket, "message", deadline());
  socket.send('{"type":"ack"}');
  assert.equal((await result)[0].toString(), '{"type":"ack"}');
  const closed = once(socket, "close", deadline());
  socket.send('{"type":"takeControl"}');
  assert.equal((await closed)[0], 1008);
});
