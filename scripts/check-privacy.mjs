import { isIP } from 'node:net';
import { basename } from 'node:path';
import { files, read } from './repository-files.mjs';
import { auditBrownfield } from './t3-web-container.mjs';

const allowedHost = new Set([
  'github.com', 'developer.apple.com', 'www.apple.com', 'www.w3.org', 'opensource.org',
  'registry.npmjs.org', 'localhost', 'api.example.com', 'example.com',
]);
const publicOrigins = new Map([
  ['scripts/check-upstream-sync.py', ['api.github.com']],
  ['Gemfile', ['rubygems.org']],
  ['hosts/dsh-mobile-link/licenses/ZCode-Apache-2.0.txt', ['www.apache.org']],
  ['hosts/dsh-mobile-link/lib/desktop-weather.mjs', ['api.open-meteo.com']],
  ['hosts/dsh-mobile-link/tools/relay-deployment-status.mjs', ['api.github.com']],
  ['hosts/dsh-mobile-link/test/deployment-ref.test.mjs', ['api.github.com']],
  ['hosts/dsh-mobile-link/test/mobile-office.test.mjs', ['schemas.openxmlformats.org', 'schemas.microsoft.com']],
  ['hosts/dsh-mobile-link/test/relay/relay.mjs', ['api.push.apple.com', 'api.sandbox.push.apple.com']],
  ['hosts/t3-mobile-link/lib/task-bark.mjs', ['api.day.app']],
  ['hosts/t3-mobile-link/test/task-bark.test.mjs', ['api.day.app']],
]);
const allowedIP = ip => ['127.0.0.1', '0.0.0.0'].includes(ip) || /^(?:192\.0\.2|198\.51\.100|203\.0\.113)\./.test(ip);
const findings = new Set(auditBrownfield());
let count = 0;
for (const file of files()) {
  ++count;
  const warn = (line, rule) => findings.add(`${file}:${line} ${rule}`);
  if (/^(?:cookies\.txt|\.env(?:\..+)?|id_rsa|credentials\.json)$|\.(?:p12|p8|pfx|key|pem|mobileprovision|ipa|log)$/i.test(basename(file))) warn(1, 'private file type');
  const bytes = read(file);
  // SVG geometry can contain adjacent unsigned decimals. Ignore just numeric path data for the IP rule.
  // All other XML, metadata and comments are scanned. Search printable strings in binary assets too.
  if (file.endsWith('.png')) {
    for (let pos = 8; pos + 12 <= bytes.length;) {
      const tag = bytes.toString('ascii', pos + 4, pos + 8);
      if (['eXIf','tEXt','iTXt','zTXt'].includes(tag)) warn(1, 'PNG contains unaudited metadata');
      pos += bytes.readUInt32BE(pos) + 12;
    }
  }
  const data = bytes.includes(0) ? bytes.toString('latin1') : bytes.toString('utf8');
  const lines = data.split(/\r?\n/);
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const ipText = file.endsWith('.svg') ? line.replace(/\bd\s*=\s*(["'])[Mm][MmLlHhVvCcSsQqTtAaZz\d+.,eE\s-]+\1/g, '') : line;
    for (const [ip] of ipText.matchAll(/(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?![\d.])/g)) {
      if (isIP(ip) === 4 && !allowedIP(ip)) warn(i+1, 'non-documentation IPv4');
    }
    if (/(?:[A-Za-z]:[\\/]+Users[\\/]+|\/(?:Users|home)\/)[\w.~-]+/i.test(line)) warn(i+1, 'personal home directory');
    if (/\b(?:gh[pousr]_[\w]{16,}|github_pat_[\w]{18,}|AKIA[0-9A-Z]{16}|AIza[\w-]{30,}|(?:sk-(?:proj-|ant-)?|xox[baprs]-)[A-Za-z0-9_-]{16,}|eyJ[\w-]{8,}\.[\w-]{8,}\.[\w-]{8,})\b|-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----/.test(line)) warn(i+1, 'credential signature');
    for (const [, value] of line.matchAll(/(?:[?&](?:k|token|api_key)=|\b(?:api[_-]?key|web[_-]?key|access[_-]?token|token|password|secret)["']?\s*[:=]\s*["'])([\w.-]{5,})/ig)) {
      if (!/^(?:test-[\w-]*placeholder|placeholder|null|false|true)$/i.test(value)) warn(i+1, 'embedded credential');
    }
    const ledgerRevision = /^upstream\/memory\/(?:t3code|magpie|dsh|magpie-remote)\.json$/.test(file) && /^\s*"(?:oldSha|newSha|candidateSha|officialSha)": "[a-f0-9]{40}",?$/.test(line);
    if (!ledgerRevision && /(?:["'])[0-9a-f]{24,}(?:["'])/i.test(line) && !(['upstream/LOCK.json', 'scripts/t3-rn-lock.json'].includes(file) && /^\s*"commit": "[a-f0-9]{40}",?\s*$/.test(line))) warn(i+1, 'opaque hexadecimal literal');
    for (const [,host] of line.matchAll(/\b(?:https?|wss?|socks5|ssh):\/\/([a-z0-9][a-z0-9.-]*)/ig)) {
      const name = host.toLowerCase();
      if (!(allowedHost.has(name) || publicOrigins.get(file)?.includes(name) || name.endsWith('.invalid') || (isIP(name) === 4 && allowedIP(name)))) warn(i+1, 'unreviewed endpoint host');
    }
    if (/\.(?:swift|[cm]?[jt]sx?)$/.test(file) && !file.startsWith('scripts/') && !file.startsWith('automation/') && !file.includes('/test') && /(?:from\s*|import\s*|require\s*\()\s*['\"]?(?:@clerk\/|Clerk\b)/i.test(line)) warn(i+1, 'unapproved authentication module');
    const domains = file.endsWith('.swift') ? (line.match(/"(?:\\.|[^"\\])*"|\/\/.*$/g) ?? []).join(' ') : line;
    if (/\b(?:[a-z0-9-]+\.)+(?:internal|lan|xyz|local)\b/i.test(domains)) warn(i+1, 'private domain');
    if (/[\w.%+-]+@[\w.-]+\.[A-Za-z]{2,}\b/.test(line.replace(/[\w.%+-]+@[\w.-]+\.invalid\b/g,''))) warn(i+1, 'personal email');
    if (/\b(?:Web[K]it|WKWeb[V]iew)\b/.test(line) && file.endsWith('.swift')) warn(i+1, 'embedded web UI');
  }
}
for (const finding of findings) console.error(finding);
console.log(`privacy: ${count} files, ${findings.size} findings`);
process.exitCode = findings.size ? 1 : 0;
