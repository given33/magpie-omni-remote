import assert from 'node:assert/strict';
import { replayUpstream } from '../lib/upstream-replay.mjs';
import { files, read } from '../../../scripts/repository-files.mjs';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import { RECONNECT_POLICY as policy, initialForceState, nextForceState, shouldForceReconnect } from '../lib/mobile-shell.mjs';

// The browser executes these rows from the start of a fresh, unsubscribed mux.
// Check their expected force totals independently, including the old 1600ms regression.
function checkTimeline(rows, path) {
  let state = initialForceState(0), forces = 0, previous = 0;
  for (const [at, method, repeats, expected] of rows) {
    assert.ok(at >= previous && repeats >= 1 && ['credentialsChanged', 'wakeCheck'].includes(method), path);
    state = nextForceState(state, { type: 'tick' }, at);
    for (let call = 0; call < repeats; call++) {
      if (!shouldForceReconnect(state, at, method)) continue;
      forces++;
      state = nextForceState(state, { type: 'forced' }, at);
    }
    assert.equal(expected, forces, `${path}: ${method} at ${at}ms expects ${expected}, policy allows ${forces}`);
    previous = at;
  }
  assert.ok(rows.some(([ms, method, n]) => method === 'wakeCheck' && n >= 10 && ms < policy.handshakeGraceMs), 'missing wake storm in grace');
  assert.ok(rows.some(([ms, method]) => method === 'credentialsChanged' && ms < policy.handshakeGraceMs), 'missing credential change in grace');
  assert.ok(forces >= 2, 'missing force after grace and minimum gap');
}

test('test and script policy numbers and Python wake timelines agree with RECONNECT_POLICY', () => {
  for (const name of files()) {
    if (!/(?:^|\/)(?:tests?\/|[^/]*Tests\/|scripts?\/|tools?\/|test[-_.]|[^/]+\.test\.)/i.test(name) ||
        !/\.(?:[cm]?js|ts|py|sh|ps1|swift|kt)$/.test(name)) continue;
    const text = read(name).toString('utf8');
    for (const [key, value] of Object.entries(policy)) {
      const literal = new RegExp(`\\b${key}["']?\\s*[:=]\\s*(\\[[\\d_, ]+\\]|[0-9][0-9_]*)`, 'g');
      for (const [, raw] of text.matchAll(literal)) assert.deepEqual(JSON.parse(raw.replaceAll('_', '')), value, `${name}: ${key}`);
    }
    if (!name.endsWith('.py')) continue;
    const unchecked = text.split('\n').filter(line => /assert\b.*(?:["'](?:__)?reconnects["'][)\s=:]+\d|\d\s*==.*__reconnects)/.test(line));
    assert.equal(unchecked.length, 0, `${name}: unchecked reconnect count; use RECONNECT_TIMELINE:\n${unchecked.map(line => line.trim()).join('\n')}`);
    const matrix = text.match(/^RECONNECT_TIMELINE\s*=\s*(\[[\s\S]*?^\])/m);
    if (matrix) checkTimeline(JSON.parse(matrix[1]), name);
    if (name.endsWith('/shell_recovery.py')) assert.ok(matrix, 'missing shell wake timeline');
  }
});

// Cross-platform source contracts for the native side of the wire. Bind each
// assertion to one method so an unrelated caller cannot satisfy a guard.
const connection = new URL('../../../MagpieOmni/Features/DSH/Connection/', import.meta.url);
const [link, store, fleet] = await Promise.all(['LinkSession', 'DSHDomainStore', 'DSHFleetAdapter'].map(
  name => readFile(new URL(`${name}.swift`, connection), 'utf8'),
));
function method(source, signature) {
  const start = source.indexOf(`func ${signature}(`);
  assert.notEqual(start, -1, signature);
  const end = source.indexOf('\n    }', start);
  assert.notEqual(end, -1, signature);
  return source.slice(start, end).replace(/\s+/g, ' ');
}

function inOrder(body, ...steps) {
  let cursor = 0;
  for (const step of steps) {
    const index = body.indexOf(step, cursor);
    assert.notEqual(index, -1, `missing or out of order: ${step}`);
    cursor = index + step.length;
  }
}

test('native reconnect authenticates before opening a mux, backs off on loss and stops on revocation', () => {
  inOrder(method(link, 'connectOnce'),
    'EndpointRace.first(desktop.candidates, desktopID: desktop.id, transport: transport)',
    'try await client.checkSession(expectedDesktopID: desktop.id)', 'client.webSocket()',
    'task.resume()', 'await onOpen?()', 'try await receive(task)');
  inOrder(method(link, 'supervise'),
    'while !Task.isCancelled', 'try await connectOnce()', 'catch LinkError.unpaired',
    'phase = .unpaired; supervisor = nil onClose?() return',
    'failures += 1', 'onClose?()', 'retry.nextDelay()', 'phase = .waiting(', 'await pause(delay)');
  const retry = read('MagpieOmni/Core/Unified/FastReconnectPolicy.swift').toString('utf8');
  assert.ok(method(link, 'pause').includes('await retry.wait(seconds)'));
  assert.ok(retry.includes('path.status == .satisfied'));
  inOrder(method(retry, 'networkReturned'), 'epoch &+= 1', 'sleepers.values', 'task.cancel()');
  assert.ok(method(retry, 'nextDelay').includes('0.15 : min(10,'));
  inOrder(method(link, 'receive'), 'self.phase != .online else { return }', 'task?.cancel(',
    'guard socket === task else { return }', 'onFrames?(batch)',
    'task.closeCode.rawValue == 4401 || reason == "unpaired" { throw LinkError.unpaired }');
});

test('a replacement mux replays ready, baselines and a session snapshot for the native subscriptions', async () => {
  const fixture = JSON.parse(await readFile(new URL('./fixtures/simulator.json', import.meta.url), 'utf8'));
  const connect = method(store, 'connect');
  const onOpen = connect.slice(connect.indexOf('next.onOpen ='), connect.indexOf('next.onFrames ='));
  const streams = [...onOpen.matchAll(/next\.open\("(\w+)", endpoint: "([^"]+)"\)/g)];
  assert.deepEqual(streams.map(([, id]) => id).sort(), ['control', 'events', 'workspaces']);
  assert.ok(onOpen.includes('catch { next.restart(); return }'));
  inOrder(connect, 'next.onClose =', 'self.link === next else { return }', 'self.isOnline = false',
    'self.hasSnapshot = false', 'self.following = nil', 'self.streams.removeAll()');
  const receive = method(store, 'receive');
  inOrder(receive, 'case "events": if value["type"].string == "ready" {', 'source.markOnline()', 'followSelection(resuming: true)');
  const follow = method(store, 'followSelection');
  inOrder(follow, 'let session = selection, id = UUID().uuidString', 'self.link === link, following == id else { return }');
  inOrder(follow, 'resumeBaseline = resuming', 'let tail = resumeBaseline == nil ? 100 : 1', '"maxMessages": .number(Double(tail))');
  const resume = method(store, 'restorePrefix');
  inOrder(resume, 'let through = transcript.cursor', '"throughSeq":', '"beforeSeq":', 'following == stream', 'page.contains(anchor)', 'transcript.merge(records)');
  const followEndpoint = follow.match(/link\.open\(id, endpoint: "([^"]+)"/)?.[1];
  const sessionId = fixture.rpc['session/list'].items[0].sessionId;
  const host = replayUpstream(fixture, { speed: Infinity });
  for (const followID of ['initial-follow', 'replacement-follow']) {
    const mux = await host.mux();
    const frames = [];
    mux.on('message', bytes => frames.push(JSON.parse(bytes)));
    const open = (streamId, endpoint, args) => mux.send(JSON.stringify({ type: 'open', streamId, endpoint, payload: { args } }));
    try {
      for (const [, id, endpoint] of streams) open(id, endpoint, {});
      // At infinite replay speed the host queues all frames with zero-delay timers.
      await new Promise(done => setTimeout(done, 0));
      for (const [, id] of streams) {
        assert.ok(receive.includes(`case "${id}":`));
        assert.equal(frames.find(f => f.streamId === id)?.value.type, id === 'events' ? 'ready' : 'baseline', id);
      }
      open(followID, followEndpoint, { request: { address: { sessionId } } });
      await new Promise(done => setTimeout(done, 0));
      assert.equal(frames.find(f => f.streamId === followID)?.value.type, 'snapshot');
    } finally { mux.close(); }
  }
});

test('native handoff requires the same family, an authenticated destination and a synchronized session', () => {
  const activate = method(fleet, 'activate');
  inOrder(activate,
    'if auto && (!automatic || isOnline || session == nil) { return false }',
    'if let source, session != nil, owner(source) != owner(target)', 'return false',
    'try await destination.checkSession(expectedDesktopID: target.id)',
    'guard desktop?.id == source?.id, selection == session, !auto || (automatic && !isOnline) else { throw CancellationError()',
    'if auto || !isOnline',
    'guard capability.supportsFailover(to: role), try await status(args).canFollow(session, role: role, running: running) else { throw',
    'RelayClaimStep.afterRequest(reply["state"].string)', 'if step == .rejected { throw',
    'if step == .awaitReceipt', 'let result = try await status(fields)', 'if result.state == "accepted" { break }',
    'try await destination.rpc("session/list"', 'guard list["items"].array.contains(where: { $0["sessionId"].string == session }) else { throw',
    'try stillCurrent(); var chosen = target', 'connect(chosen, session: session); return true');
});
