import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmdirSync, unlinkSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { root } from './repository-files.mjs';

const dir = mkdtempSync(join(root, 'm1-gate-test-'));
const run = (gate, expected, diagnostics) => {
  const child = spawnSync(process.execPath, [`scripts/check-${gate}.mjs`], { cwd: root, encoding: 'utf8' });
  assert.equal(child.status, expected, child.stderr);
  for (const item of diagnostics) assert.ok(child.stderr.includes(item), `Missing diagnostic: ${item}`);
  console.log(`${gate} exit=${child.status} ${child.stdout.trim()} ${diagnostics.join(', ')}`);
};
const testFile = (name, text, fn) => {
  const path = join(dir, name);
  writeFileSync(path, text);
  try { fn(); } finally { unlinkSync(path); }
};
try {
  const embeddedUI = 'Web' + 'Kit';
  const sample = [ ['10','0','0','27'].join('.'), 'ghp_' + 'x'.repeat(28),
    ['','Users','fixture-user','checkout'].join('/'), 'https:' + '//fixture' + '.lan', `import ${embeddedUI}` ].join('\n');
  testFile('negative.swift', sample, () => {
    run('privacy', 1, ['non-documentation IPv4','credential signature','personal home directory','unreviewed endpoint host','embedded web UI']);
    run('ios-compat', 1, ['prohibited web framework']);
  });
  testFile('availability.swift', 'func render() { if #available(iOS 26.0, *) { view.glassEffect() } else { view.glassEffect() }; MeshGradient() }', () => {
    run('ios-compat', 1, ['glassEffect requires iOS 26','MeshGradient requires iOS 18']);
  });
  testFile('module.swift', 'import UnlinkedTestModule', () => {
    run('ios-compat', 1, ['unapproved Swift module']);
  });
  testFile('Package.swift', '.package(url: "https://package.example.invalid", from: "1.0.0")', () => {
    run('ios-compat', 1, ['only repository-local package dependencies permitted']);
  });
  testFile('allowed.swift', '// 192.0.2.33 198.51.100.8 203.0.113.9 127.0.0.1 0.0.0.0\nfunc render() { if #available(iOS 18.0, *) { MeshGradient() } }', () => {
    run('privacy', 0, []); run('ios-compat', 0, []);
  });
} finally { rmdirSync(dir); }
