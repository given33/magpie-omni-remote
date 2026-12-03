"""Validate the XcodeGen graph and native DSH source inventory. Requires PyYAML."""
from pathlib import Path
import plistlib
import re
import yaml

root = Path(__file__).resolve().parents[1]
project = yaml.safe_load((root / 'project.yml').read_text('utf-8'))
targets = project['targets']
assert project['options']['deploymentTarget']['iOS'] == '17.0'
assert project['packages'] == {name: {'path': f'Packages/{name}'} for name in ('DSHCore', 'T3MobileCore')}
assert (root / 'Packages/DSHCore/Package.swift').is_file()
for name in ('MagpieOmni', 'MagpieOmniTests', 'TaskIsland'):
    target = targets[name]
    assert target['platform'] == 'iOS'
    for source in target['sources']:
        assert (root / (source['path'] if isinstance(source, dict) else source)).is_dir()
    if 'info' in target:
        actual = plistlib.loads((root / target['info']['path']).read_bytes())
        assert all(actual[k] == v for k, v in target['info']['properties'].items())
assert all({'package': 'DSHCore'} in targets[name]['dependencies'] for name in ('MagpieOmni', 'MagpieOmniTests'))
assert {'target': 'TaskIsland', 'embed': True} in targets['MagpieOmni']['dependencies']
extension = targets['TaskIsland']
assert extension['type'] == 'app-extension'
assert set(extension['sources']) == {'SharedTaskUI', 'TaskIsland'}
assert extension['settings']['base']['PRODUCT_BUNDLE_IDENTIFIER'] == 'app.magpieomni.remote.TaskIsland'
assert extension['info']['properties']['NSExtension']['NSExtensionPointIdentifier'] == 'com.apple.widgetkit-extension'
info = targets['MagpieOmni']['info']['properties']
assert info['NSSupportsLiveActivities'] is True
ats = info['NSAppTransportSecurity']
assert ats == {'NSAllowsArbitraryLoads': True}, 'Magpie ATS settings'

# The native DSH client secures its routes independently of the app-wide ATS settings.
connection = root / 'MagpieOmni/Features/DSH/Connection'
pairing = (root / 'Packages/DSHCore/Sources/DSHCore/Pairing.swift').read_text('utf-8')
tls = (connection / 'PinnedTransport.swift').read_text('utf-8')
link = (connection / 'LinkSession.swift').read_text('utf-8')
assert r'var baseURL: URL { URL(string: "https://\(authority)/")!' in pairing, 'DSH endpoints require HTTPS'
assert 'c.scheme = "wss"; req.url = c.url' in tls and 'transport.streams.webSocketTask(with: req)' in tls, 'pinned WSS mux'
assert 'lease = PinnedTransport.lease(desktop)' in link and 'var transport: PinnedTransport { lease.value }' in link
assert 'pool.acquire([desktop.id, desktop.fingerprint]' in tls and 'create: { PinnedTransport(fingerprint: desktop.fingerprint) }' in tls, 'pool by desktop and pin'
assert 'URLSession(configuration: config, delegate: self,' in tls, 'pinned session delegate'
assert re.search(r'if PinnedTransport\.spkiFingerprint\(of: trust\) == fingerprint \{\s*'
                 r'completionHandler\(\.useCredential, URLCredential\(trust: trust\)\)\s*\} else \{\s*'
                 r'completionHandler\(\.cancelAuthenticationChallenge, nil\)', tls), 'reject a different leaf key'
for step in ('let leaf = chain.first', 'SecCertificateCopyKey(leaf)', '== kSecAttrKeyTypeECSECPrimeRandom as String',
             'kSecAttrKeySizeInBits as String] as? Int == 256', 'Fingerprint.p256SPKI(rawPoint: Array(raw))',
             'SHA256.hash(data: Data(spki))'):
    assert step in tls, f'DSH leaf P-256 SPKI verification: {step}'
assert re.search(r'willPerformHTTPRedirection[^{}]+\{\s*completionHandler\(nil\)\s*\}', tls), 'reject redirects'
assert set(info['CFBundleURLTypes'][0]['CFBundleURLSchemes']) == {'dshmobile', 't3mobile', 'magpieomni'}
for key in ('NSLocalNetworkUsageDescription', 'NSCameraUsageDescription', 'NSMicrophoneUsageDescription', 'NSSpeechRecognitionUsageDescription'):
    assert info[key].strip()
view_dir = root / 'MagpieOmni/Features/DSH/Views'
files = {f.stem: f.read_text('utf-8-sig') for f in view_dir.glob('*.swift')}
# Verify an actual construction path from the shell, including trailing-closure initializers.
views = {name: path for path, source in files.items() for name in re.findall(r'\bstruct (\w+)\s*:\s*View\b', source)}
reachable = {'DSHRootView'}
while True:
    found = {views[name] for key in reachable for name in re.findall(r'\b(\w+)\s*[({]', files[key]) if name in views}
    if not found - reachable:
        break
    reachable |= found
expected = set('AgentPresetsSheet BackgroundJobs Composer ConversationView DesktopBrowserSheets DetailSheets DictationSheet GoalSheet HostSettings ImageAttachmentSheet InteractionSheet MarkdownView NativePluginPanels PluginManagerView Primitives ProcessViews DSHProvidersView QueueSheet ScheduleRuleFields SchedulesSheet SessionActions SessionListView DSHSettingsView SubagentsSheet TerminalsSheet WorkspaceFiles VoiceDictationSheet TaskPushSettings PairingView QRCapture DSHBatchSessions'.split())
assert not (expected - reachable), sorted(expected - reachable)
assert 'DSHRootView()' in (root / 'MagpieOmni/App/OmniShell.swift').read_text('utf-8')
for folder in ('MagpieOmni', 'Packages', 'SharedTaskUI', 'TaskIsland', 'MagpieOmniTests'):
    for path in (root / folder).rglob('*.swift'):
        assert not re.search('WKWeb' + 'View|Web' + 'Kit|OfficialWeb' + 'View|Resume' + 'Snapshot', path.read_text('utf-8-sig')), path
for path, source in files.items():
    assert not re.search(r'(?:UI)?Color\(\s*(?:red|white):|\bcolor\(0x', source), path
print('iOS 17.0; local DSHCore; app, embedded TaskIsland and tests; paired schemes, permissions and Magpie ATS verified; DSH HTTPS/WSS and leaf P-256 SPKI source checks passed')
print(f'{len(reachable)} reachable DSH view source files: ' + ', '.join(sorted(reachable)))
print('Swift source checks: 0 embedded web references; 0 legacy DSH surface palette literals')
