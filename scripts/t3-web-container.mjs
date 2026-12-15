// T3 RN Brownfield audit. File-level grants never authorize a sibling presentation.
import { files, read } from './repository-files.mjs';

const feature = 'MagpieOmni/Features/T3Code/';
export const rnHost = feature + 'RNHost/T3ReactNativeHost.swift';
export const rnTabView = feature + 'RNHost/T3ReactNativeTabView.swift';
export const rnCoordinator = feature + 'RNBridge/MagpieOmniBridgeCoordinator.swift';
export const rnAdapter = feature + 'RNBridge/MagpieNativeSessionAdapter.swift';
export const rnContract = feature + 'RNBridge/MagpieBridgeContract.swift';
const extraModules = new Map([
  [rnHost, new Set(['Expo', 'ExpoModulesCore', 'React', 'ReactAppDependencyProvider'])],
  [feature + 'RNHost/MagpieExpoAppDelegate.swift', new Set(['Expo'])],
  [rnCoordinator, new Set(['ExpoModulesCore'])],
  ['MagpieOmniTests/T3RNBridgeTests.swift', new Set(['ExpoModulesCore'])],
]);
export const isBrownfieldModule = (path, module) => extraModules.get(path)?.has(module) === true;
export function auditBrownfield() {
  const present = new Set(files());
  const requirements = new Map([
    [rnHost, ['final class T3ReactNativeHost', 'ExpoReactNativeFactory(delegate:', 'MagpieOmniBridgeModule.self',
      'persistentRootView', 'surfaceViewController', 'owner.addChild(surface)', 'surface.didMove(toParent: owner)',
      'surface.willMove(toParent: nil)', 'surface.removeFromParent()', 'surfaceViewController.view.addSubview(root)',
      'RCTAppDependencyProvider()', 'withModuleName: "T3Sessions"',
      '$0.user == nil', '$0.password == nil', '$0.query == nil', '$0.fragment == nil']],
    [rnTabView, ['struct T3ReactNativeTabView: UIViewRepresentable', 'host.rootView(initialProps:', 'uiView.detach()',
      'host.attachSurface(to: owner, container: self)', 'host.detachSurface(from: self)']],
    [feature + 'RNHost/MagpieExpoAppDelegate.swift', ['class MagpieExpoAppDelegate: ExpoAppDelegate',
      'super.application(application, didFinishLaunchingWithOptions: launchOptions)']],
    [feature + 'RNBridge/MagpieDictationBridgeAdapter.swift', ['freshGestureAfterPermissions: true',
      'self.revision == active', 'func cancelAll()', 'driver.cancel()']],
    [rnCoordinator, ['Name("MagpieOmniBridge")', 'activationRevision == revision',
      'activeState = nil; dictation.cancelAll()', 'matches(request.hostId, request.generation)',
      'onRouteChanged?(request)', 'onFirstPaint?(request)', 'onHostAction?(request.kind)']],
    [rnAdapter, ['let policy: T3PinPolicy', 'policy.decision(for: challenge)',
      'willPerformHTTPRedirection', 'completionHandler(nil)', 'URLSessionConfiguration.ephemeral',
      'config.httpCookieStorage = nil', 'config.httpShouldSetCookies = false', 'config.urlCredentialStorage = nil',
      'config.urlCache = nil', 'config.requestCachePolicy = .reloadIgnoringLocalCacheData',
      'try hello.verify(node.host, pin: node.fingerprint)', 'try sync.verify(node.host)',
      'descriptor.environmentId == environmentId', 'generation == active',
      'expected == generation', 'session?.invalidateAndCancel()',
      'prefix.isEmpty || url.path == prefix || url.path.hasPrefix(prefix + "/")',
      'Self.canonicalPath(parts.percentEncodedPath)', 'Self.allowedHeaders.contains(key.lowercased())',
      'http.url == expected', '!(300...399).contains(http.statusCode)',
      'throw MagpieBridgeError.redirectRejected']],
    [feature + 'Connection/T3PinnedTransport.swift', ['let leaf = chain.first',
      'Fingerprint.certificatePin(SecCertificateCopyData(leaf)', 'return actual == fingerprint',
      '.cancelAuthenticationChallenge', 'URLSessionConfiguration.ephemeral', 'completionHandler(nil)']],
    ['Packages/T3MobileCore/Sources/T3MobileCore/Fingerprint.swift', [
      'rawPoint.count == 65', 'rawPoint.first == 4', 'from <= now, now < until', 'actual == expected']],
    [feature + 'Connection/T3DomainStore.swift', ['rnInitialProps: MagpieHostInitialProps?',
      'bridgeCoordinator.activateHost(', 'await bridge.deactivate()', 'bridgeCoordinator.onRouteChanged',
      'bridgeCoordinator.onFirstPaint', 'bridgeCoordinator.onHostAction', 'rnRevision == revision']],
    [feature + 'Views/T3RootView.swift', ['T3ReactNativeTabView(initialProps: initialProps)', 'if !store.painted']],
    ['MagpieOmni/App/MagpieOmniApp.swift', ['@UIApplicationDelegateAdaptor(MagpieExpoAppDelegate.self)']],
    ['MagpieOmni/App/OmniShell.swift', ['await t3.observeReactNative()']],
    ['MagpieOmni/Features/Settings/SettingsView.swift', ['t3.rnInitialProps']],
  ]);
  const findings = [];
  const warn = (path, message) => findings.push(`${path}: RN Brownfield ${message}`);
  for (const [path, checks] of requirements) {
    if (!present.has(path)) { warn(path, 'missing security boundary'); continue; }
    const source = read(path).toString('utf8');
    for (const text of checks) if (!source.includes(text)) warn(path, `incomplete security boundary (${text})`);
  }
  if (present.has(rnContract)) {
    const source = read(rnContract).toString('utf8');
    const body = source.match(/struct MagpieHostInitialProps[^\{]*\{([^}]+)\}/s)?.[1] ?? '';
    const fields = [...body.matchAll(/\b(?:let|var)\s+(\w+)\s*:/g)].map(m => m[1]);
    const expected = 'embeddedMode hostId environmentId hostLabel httpBaseUrl wsUrl generation permissions initialThreadId bottomTabInset colorScheme'.split(' ');
    if (fields.length !== expected.length || fields.some(f => !expected.includes(f))) warn(rnContract, 'credential-free initialProps schema changed');
  } else warn(rnContract, 'missing initialProps contract');
  if (present.has(rnHost)) {
    const source = read(rnHost).toString('utf8');
    if (/root\.removeFromSuperview\(\)|window\.insertSubview\(host/.test(source)) warn(rnHost, 'unsafe retained surface reparenting');
    const projection = source.slice(source.indexOf('var result: [String: Any]'), source.indexOf('return result'));
    if (/\.(?:token|cookie|secret|ticket)\b|["'](?:token|cookie|secret|authorization|ticket)["']\s*(?:\]|:)/i.test(projection)) warn(rnHost, 'credentials in initialProps projection');
  }
  for (const manifest of ['Podfile', 'Gemfile']) {
    if (!present.has(manifest)) { warn(manifest, 'missing pinned dependency manifest'); continue; }
    const text = read(manifest).toString('utf8');
    if (manifest === 'Podfile') {
      for (const invariant of ["platform :ios, '18.0'", "lock.fetch('excludedNativeModules')", 'use_expo_modules!', 'use_react_native!']) {
        if (!text.includes(invariant)) warn(manifest, 'incomplete pinned dependency boundary');
      }
      if (/^\s*pod\s*[("']/m.test(text)) warn(manifest, 'unapproved direct native module');
    } else {
      const gems = [...text.matchAll(/^\s*gem\s+["']([^"']+)["'],\s*["']([^"']+)["']/gm)].map(m => [m[1], m[2]]);
      if (JSON.stringify(gems) !== JSON.stringify([['cocoapods', '1.16.2'], ['xcodeproj', '1.27.0'], ['nkf', '0.2.0']])) warn(manifest, 'unapproved build dependency');
    }
  }
  for (const path of present) {
    if (!path.endsWith('.swift') || !path.startsWith('MagpieOmni/')) continue;
    const source = read(path).toString('utf8');
    if (/\b(?:OfficialWebView|BrowserSession|observeBrowser|WKWebView|WKWebsiteDataStore|WebKit)\b/.test(source)) warn(path, 'prohibited outer web container');
    if (/\b(?:RNBridge|RNHost)\//.test(path)) {
      const common = new Set(['Foundation', 'T3MobileCore', 'Security', 'Combine', 'UIKit', 'SwiftUI', 'OSLog']);
      for (const match of source.matchAll(/^\s*(?:@\w+\s+)*(?:(?:public|package|internal|fileprivate|private)\s+)?import\s+(\w+)/gm)) {
        if (!common.has(match[1]) && !isBrownfieldModule(path, match[1])) warn(path, 'unapproved native module');
      }
      if (/\bClerk\b|@clerk\/|\b(?:ExpoUpdates|ExpoDevLauncher|ExpoWidgets)\b/i.test(source)) warn(path, 'unapproved authentication or native module');
      if (/URLSession\.shared|URLSessionConfiguration\.default/.test(source)) warn(path, 'unisolated networking');
    }
  }
  return [...new Set(findings)];
}
