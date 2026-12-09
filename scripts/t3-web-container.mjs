// Exact source boundary for the imported T3 container. Other product UI remains native.
import { files, read } from './repository-files.mjs';

export const officialWeb = 'MagpieOmni/Features/T3Code/Views/OfficialWebView.swift';
export const browserSession = 'MagpieOmni/Features/T3Code/Connection/BrowserSession.swift';
const boundary = new Set([officialWeb, browserSession]);
export const isOfficialContainer = path => boundary.has(path);
export function auditOfficialContainer() {
  const present = new Set(files());
  const requirements = new Map([
    [officialWeb, [
      'struct OfficialWebView: UIViewRepresentable',
      'policy: T3PinPolicy', 'policy = T3PinPolicy(endpoint: s.endpoint, fingerprint: s.fingerprint)',
      'policy.accepts(trust)', 'policy.decision(for: challenge)',
      'WKWebsiteDataStore(forIdentifier: session.storeID)', 'httpCookieStore.setCookie(s.cookie)',
      'compileContentRuleList', 's.endpoint.authority', '"type": "block"',
      's.endpoint.matches(u)', 's.endpoint.matches(response.response.url)',
      'action.targetFrame?.isMainFrame == true', 'action.sourceFrame.isMainFrame',
      'm.frameInfo.isMainFrame', 'trusted(m.webView)', 's.endpoint.matches(m.frameInfo.request.url)',
      'o.protocol == "https"', '(o.port == 0 ? 443 : o.port) == (s.origin.port ?? 443)',
      'data.count <= 32768', 'Wire.handler', 'BridgeEvent.self',
      'window.__T3_MOBILE_BRIDGE__', 'toggleSidebar()', 'openRoute(route)', 'insertDraft(text)',
      'setKeyboard(px, ms)', 'reconnect()', 'voiceEvent(event)',
      'willPerformHTTPRedirection', 'decisionHandler(.cancel)',
    ]],
    [browserSession, [
      'struct BrowserSession: Identifiable', 'Fingerprint.digest', '"browser:" + id + ":" + pin',
      '"Set-Cookie"', 'flags.contains("samesite=strict")', '!flags.contains(where: { $0.hasPrefix("domain=") })',
      'c.isHTTPOnly', 'c.isSecure', 'c.path == "/"', 'Wire.validSecret(c.value)',
      '(1...3600).contains(age)', 'expiresAt > Date()',
    ]],
    ['MagpieOmni/Features/T3Code/Connection/T3PinnedTransport.swift', [
      'let leaf = chain.first', 'Fingerprint.certificatePin(SecCertificateCopyData(leaf)',
      'return actual == fingerprint', '.cancelAuthenticationChallenge',
    ]],
    ['Packages/T3MobileCore/Sources/T3MobileCore/Fingerprint.swift', [
      'rawPoint.count == 65', 'rawPoint.first == 4', 'from <= now, now < until', 'actual == expected',
    ]],
    ['MagpieOmni/Features/T3Code/Connection/T3APIClient.swift', [
      'request(WebSessionResponse.self, Wire.webSession, "POST", token: node.token)',
      'try result.value.verify(node.host)',
    ]],
  ]);
  const findings = [];
  for (const [path, checks] of requirements) {
    if (!present.has(path)) { findings.push(`${path}: missing official T3 security boundary`); continue; }
    const source = read(path).toString('utf8');
    for (const text of checks) {
      if (!source.includes(text)) findings.push(`${path}: incomplete official T3 security boundary`);
    }
  }
  return [...new Set(findings)];
}
