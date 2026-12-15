import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, unlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, dirname, join, resolve } from 'node:path';
import { files, root } from './repository-files.mjs';
import { rnAdapter, rnHost, rnContract, rnCoordinator } from './t3-web-container.mjs';

// Both positive and negative cases audit an isolated copy. No production file is ever mutated.
const temporaryRoot = realpathSync(tmpdir());
const fixture = mkdtempSync(join(temporaryRoot, 'omni-rn-gates-'));
let cases = 0;
const failures = [];
const run = (gate, expected, diagnostics = []) => {
  const child = spawnSync(process.execPath, [join(root, `scripts/check-${gate}.mjs`)], {
    cwd: root, env: { ...process.env, OMNI_AUDIT_ROOT: fixture }, encoding: 'utf8',
  });
  if (child.status !== expected) failures.push(`${gate}: expected exit=${expected}, got ${child.status}: ${child.stderr || child.error?.message}`);
  for (const diagnostic of diagnostics) if (!child.stderr.includes(diagnostic)) failures.push(`${gate}: missing ${diagnostic}: ${child.stderr}`);
  cases++;
  console.log(`${gate} exit=${child.status} ${diagnostics.join(', ') || `baseline expected=${expected}`}`);
};
const mutate = (relative, transform, verify) => {
  const path = join(fixture, relative), original = readFileSync(path, 'utf8');
  const changed = transform(original);
  if (changed === original) { failures.push(`Mutation did not apply: ${relative}`); return; }
  try { writeFileSync(path, changed); verify(); } finally { writeFileSync(path, original); }
};
const extra = (relative, text, verify) => {
  const path = join(fixture, relative); mkdirSync(dirname(path), { recursive: true });
  try { writeFileSync(path, text); verify(); } finally { unlinkSync(path); }
};
const blockedBoundary = diagnostic => () => {
  for (const gate of ['privacy', 'ios-compat']) run(gate, 1, [diagnostic]);
};
try {
  for (const relative of files()) {
    const destination = join(fixture, relative); mkdirSync(dirname(destination), { recursive: true });
    copyFileSync(join(root, relative), destination);
  }
  run('privacy', 0); run('ios-compat', 0);
  for (const [relative, invariant] of [
    ['MagpieOmni/Features/T3Code/Connection/T3PinnedTransport.swift', 'return actual == fingerprint'],
    [rnAdapter, 'completionHandler(nil)'],
    [rnAdapter, '!(300...399).contains(http.statusCode)'],
    [rnAdapter, 'prefix.isEmpty || url.path == prefix || url.path.hasPrefix(prefix + "/")'],
    [rnAdapter, 'expected == generation'],
    [rnAdapter, 'config.httpCookieStorage = nil'],
    [rnAdapter, 'config.urlCache = nil'],
    [rnCoordinator, 'activationRevision == revision'],
    [rnHost, 'MagpieOmniBridgeModule.self'],
    [rnHost, 'owner.addChild(surface)'],
    [rnHost, 'surface.didMove(toParent: owner)'],
    [rnHost, 'surface.removeFromParent()'],
  ]) {
    mutate(relative, source => source.replaceAll(invariant, 'removedSecurityCheck'), blockedBoundary(`${relative}: RN Brownfield incomplete security boundary (${invariant})`));
  }
  mutate(rnHost, source => source + '\nfunc unsafeSurface(root: UIView) { root.removeFromSuperview() }', blockedBoundary(`${rnHost}: RN Brownfield unsafe retained surface reparenting`));
  mutate('Podfile', source => source + "\npod 'UnapprovedNativeModule'\n", blockedBoundary('Podfile: RN Brownfield unapproved direct native module'));
  mutate('Gemfile', source => source + "\ngem 'unapproved-build-dependency', '1.0.0'\n", blockedBoundary('Gemfile: RN Brownfield unapproved build dependency'));
  mutate(rnHost, source => source.replace('return result', 'result["token"] = "synthetic"; return result'), blockedBoundary('credentials in initialProps projection'));
  mutate(rnContract, s => s.replace('let embeddedMode: String', 'let token: String\n  let embeddedMode: String'), blockedBoundary('credential-free initialProps schema changed'));
  for (const declaration of ['import UnapprovedNativeModule', 'import Clerk', 'import Web' + 'Kit',
    'struct Official' + 'WebView {}', 'final class WKWeb' + 'View {}']) {
    mutate(rnHost, s => s + '\n' + declaration, () => {
      run('ios-compat', 1, [declaration.includes('import') && !declaration.includes('Web') ? 'unapproved Swift module' : `${rnHost}: RN Brownfield prohibited outer web container`]);
      run('privacy', 1, [declaration.includes('import') && !declaration.includes('Web') ? `${rnHost}: RN Brownfield unapproved` : `${rnHost}: RN Brownfield prohibited outer web container`]);
    });
  }
  for (const folder of ['T3Code', 'Loop', 'Agents']) {
    extra(`MagpieOmni/Features/${folder}/UntrustedContainer.swift`, 'import Web' + 'Kit\nstruct Extra: UIViewRepresentable {}', () => {
      run('privacy', 1, ['embedded web UI']);
      run('ios-compat', 1, ['prohibited web framework', 'non-SwiftUI presentation']);
    });
  }
  extra('negative.swift', [['10', '0', '0', '27'].join('.'), 'ghp_' + 'x'.repeat(28),
    ['', 'Users', 'fixture-user', 'checkout'].join('/'), 'https:' + '//fixture' + '.lan'].join('\n'),
    () => run('privacy', 1, ['non-documentation IPv4', 'credential signature', 'personal home directory', 'unreviewed endpoint host']));
  extra('availability.swift', 'func render() { if #available(iOS 26.0, *) { view.glassEffect() } else { view.glassEffect() } }',
    () => run('ios-compat', 1, ['glassEffect requires iOS 26']));
  extra('Package.swift', '.package(url: "https://package.example.invalid", from: "1.0.0")',
    () => run('ios-compat', 1, ['only repository-local package dependencies permitted']));
  extra('allowed.swift', '// 192.0.2.33 198.51.100.8 203.0.113.9\nfunc render() { MeshGradient(); if #available(iOS 26.0, *) { view.glassEffect() } }',
    () => { run('privacy', 0); run('ios-compat', 0); });
  run('privacy', 0); run('ios-compat', 0);
} finally {
  assert.equal(dirname(resolve(fixture)), temporaryRoot);
  assert.ok(basename(fixture).startsWith('omni-rn-gates-'));
  rmSync(fixture, { recursive: true, force: true });
}
for (const failure of failures) console.error(failure);
console.log(`test-gates: ${cases} isolated checks executed, ${failures.length} failures; temporary fixture removed`);
process.exitCode = failures.length ? 1 : 0;
