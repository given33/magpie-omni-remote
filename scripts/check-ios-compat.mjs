import { files, read } from './repository-files.mjs';
import { auditBrownfield, isBrownfieldModule, rnTabView } from './t3-web-container.mjs';

const minimum = new Map();
for (const symbol of `Glass glassEffect glassEffectID glassEffectUnion glassEffectTransition GlassEffectContainer glass glassProminent ToolbarSpacer tabBarMinimizeBehavior tabViewBottomAccessory safeAreaBar backgroundExtensionEffect buttonSizing UIGlassEffect UIGlassContainerEffect`.split(' ')) minimum.set(symbol, 26);
for (const symbol of `Tab TabSection UITab UITabGroup sidebarAdaptable MeshGradient navigationTransition matchedTransitionSource zoom onScrollGeometryChange onScrollPhaseChange onScrollVisibilityChange onScrollTargetVisibilityChange ScrollPosition presentationSizing toolbarVisibility toolbarBackgroundVisibility TextRenderer textRenderer`.split(' ')) minimum.set(symbol, 18);
const findings = auditBrownfield();
let swiftFiles = 0, references = 0;
// Mask comments and Swift strings, preserving offsets for diagnostics. Nested block comments and raw
// multiline string literals are common in the upstream DTO tests.
function codeOnly(source) {
  const out = source.split('');
  const erase = (a,b) => { for (let i=a;i<b;i++) if (out[i] !== '\n') out[i] = ' '; };
  const start = /\/\/|\/\*|#*"(?:"")?/g;
  for (let m; (m = start.exec(source)); ) {
    let end = start.lastIndex;
    if (m[0] === '//') {
      const eol = source.indexOf('\n', end); end = eol < 0 ? source.length : eol;
    } else if (m[0] === '/*') {
      const nest = /\/\*|\*\//g; nest.lastIndex = end; let depth = 1;
      while (depth) { const token = nest.exec(source); if (!token) { end = source.length; break; }
        depth += token[0] === '/*' ? 1 : -1; end = nest.lastIndex; }
    } else {
      const hashes = m[0].split('"')[0]; const quote = m[0].slice(hashes.length);
      const stop = quote + hashes, escape = '\\' + hashes;
      while (end < source.length) {
        if (source.startsWith(stop, end)) { end += stop.length; break; }
        if (source.startsWith(escape, end)) end += escape.length;
        end++;
      }
    }
    erase(m.index, end); start.lastIndex = end;
  }
  return out.join('');
}
const localAndSystemModules = new Set('AVFoundation ActivityKit Charts Combine CoreGraphics CoreImage CoreMedia CryptoKit Darwin DSHCore T3MobileCore Foundation Glibc MagpieOmni Network Observation OSLog PackageDescription Photos PhotosUI QuickLook Security Speech SwiftData SwiftUI UIKit UniformTypeIdentifiers UserNotifications WidgetKit XCTest'.split(' '));
function auditSwift(path, source) {
  swiftFiles++;
  const text = codeOnly(source);
  for (const match of text.matchAll(/^\s*(?:@[\w()]+\s+)*(?:(?:public|package|internal|fileprivate|private)\s+)?import\s+(?:(?:struct|class|enum|func|var|protocol|typealias)\s+)?(\w+)/gm)) {
    if (!localAndSystemModules.has(match[1]) && !isBrownfieldModule(path, match[1])) findings.push(`${path}: unapproved Swift module ${match[1]}`);
  }
  const scopes = [{ version: 18 }];
  let pending = 0, guardVersion = 0, line = 1, last = 0;
  const tokens = /(@available|#available)\s*\(\s*iOS\s+(\d+)(?:\.\d+)*\s*,[^)]*\)|\bguard\b|[{};]|[A-Za-z_]\w*/g;
  for (const m of text.matchAll(tokens)) {
    line += text.slice(last,m.index).split('\n').length-1; last = m.index;
    const word = m[0], current = scopes.at(-1);
    if (m[1]) {
      pending = Number(m[2]);
      if (m[1] === '#available' && /\bguard\s*$/.test(text.slice(Math.max(0,m.index-20),m.index))) guardVersion = pending;
    } else if (word === '{') {
      scopes.push({ version: Math.max(current.version, guardVersion ? 0 : pending), after: guardVersion });
      pending = guardVersion = 0;
    } else if (word === '}') {
      if (scopes.length > 1) { const finished = scopes.pop(); if (finished.after) scopes.at(-1).version = Math.max(scopes.at(-1).version,finished.after); }
      pending = guardVersion = 0;
    } else if (word === ';') { pending = guardVersion = 0; }
    else if (minimum.has(word)) {
      // The local property named glass is not the .glass button style.
      if (word === 'glass' && !/\.\s*$/.test(text.slice(Math.max(0,m.index-5),m.index))) continue;
      references++;
      if (Math.max(current.version,pending) < minimum.get(word)) findings.push(`${path}:${line} ${word} requires iOS ${minimum.get(word)}`);
    }
    if (/^(?:Web[K]it|WKWeb[V]iew)$/.test(word)) findings.push(`${path}:${line} prohibited web framework`);
    if (path.startsWith('MagpieOmni/') && path !== rnTabView && /^(?:UIViewRepresentable|UIViewControllerRepresentable)$/.test(word)) findings.push(`${path}:${line} non-SwiftUI presentation`);
  }
}
for (const path of files()) {
  if (path.endsWith('.swift')) auditSwift(path,read(path).toString('utf8'));
  if (path !== 'Podfile' && /(?:^|\/)(?:Podfile(?:\.lock)?|Cartfile(?:\.resolved)?|Package\.resolved)$|\.(?:xcframework|framework)\//.test(path)) findings.push(`${path}: external package artifact`);
  if (path.endsWith('Package.swift') && /\.package\s*\((?!\s*(?:name\s*:\s*"[^"\n]+"\s*,\s*)?path\s*:\s*"(?!\/|[A-Z]:|\.\.\/))/.test(read(path).toString())) findings.push(`${path}: only repository-local package dependencies permitted`);
  if (/\.ya?ml$/.test(path) && (path === 'project.yml' || !path.startsWith('.github/'))) {
    const yaml = read(path).toString().replace(/^\s*#.*$/gm,'');
    if (path === 'project.yml' && !/deploymentTarget:\s*\n\s+iOS:\s*["']18\.0["']/.test(yaml)) findings.push(`${path}: expected iOS 18.0`);
    if (/\b(?:url|github|carthage|framework|binaryTarget)\s*:|\bXCRemoteSwiftPackageReference\b/i.test(yaml)) findings.push(`${path}: external project dependency`);
  }
}
for (const diagnostic of findings) console.error(diagnostic);
console.log(`ios-compat: ${swiftFiles} Swift files, ${references} availability-sensitive references, ${findings.length} findings`);
process.exitCode = findings.length ? 1 : 0;
