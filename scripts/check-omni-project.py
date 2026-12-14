"""Check both local packages, the app graph, pinned transports and the mobile host contract."""
import json
import re
from pathlib import Path

from pathlib import Path
import plistlib
import re
import yaml

root = Path(__file__).resolve().parents[1]
project = yaml.safe_load((root / 'project.yml').read_text('utf-8'))
targets = project['targets']
assert project['options']['deploymentTarget']['iOS'] == '18.0'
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
assert info['UIViewControllerBasedStatusBarAppearance'] is True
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
for key in ('NSLocalNetworkUsageDescription', 'NSCameraUsageDescription', 'NSPhotoLibraryUsageDescription',
            'NSPhotoLibraryAddUsageDescription', 'NSMicrophoneUsageDescription', 'NSSpeechRecognitionUsageDescription'):
    assert info[key].strip()

for name in ('MagpieOmni', 'MagpieOmniTests'):
    assert {'package': 'T3MobileCore'} in targets[name]['dependencies']
core = root / 'Packages/T3MobileCore'
assert 'platforms: [.iOS(.v17), .macOS(.v13)]' in (core / 'Package.swift').read_text('utf-8')
feature = root / 'MagpieOmni/Features/T3Code'
shell = (root / 'MagpieOmni/App/OmniShell.swift').read_text('utf-8')
tabs = (root/'MagpieOmni/App/MainTabView.swift').read_text('utf-8')
root_view = (root/'MagpieOmni/App/RootView.swift').read_text('utf-8')
assert 'RootView()' in shell and 'MainTabView()' in root_view
assert 'DSHRootView()' not in shell and 'case .sessions: T3RootView()' in tabs
assert '.safeAreaInset(edge: .top)' not in shell
assert 'defaultPinned: [AppPage] = [.agents, .usage, .routing, .sessions]' in tabs
views = {p.stem: p.read_text('utf-8') for p in (feature / 'Views').glob('*.swift')}
t3root = views['T3RootView']
for call in ('T3ReactNativeTabView(initialProps: initialProps)', 'T3PairingView()'):
    assert call in t3root, call
assert 'FleetToolbarButton()' not in t3root and 'T3DictationSheet(' not in t3root
assert 'observeReactNative()' in shell
assert '.safeAreaInset' not in t3root
assert 'MagpieNavigationContainer {' in t3root
assert not any(name in views for name in ('T3SidebarView', 'T3ThreadDetailView', 'T3ComposerView', 'T3DiffSheet'))
rn_host = (feature/'RNHost/T3ReactNativeHost.swift').read_text('utf-8')
rn_tab = (feature/'RNHost/T3ReactNativeTabView.swift').read_text('utf-8')
rn_bridge = (feature/'RNBridge/MagpieOmniBridgeCoordinator.swift').read_text('utf-8')
app_delegate = (feature/'RNHost/MagpieExpoAppDelegate.swift').read_text('utf-8')
app = (root/'MagpieOmni/App/MagpieOmniApp.swift').read_text('utf-8')
for text in ('class T3ReactNativeHost', 'ExpoReactNativeFactory(delegate:', 'MagpieOmniBridgeModule.self', 'persistentRootView'):
    assert text in rn_host, text
assert 'T3ReactNativeTabView: UIViewRepresentable' in rn_tab
for text in ('class MagpieOmniBridgeCoordinator', 'Name("MagpieOmniBridge")', 'activationRevision == revision'):
    assert text in rn_bridge, text
assert 'MagpieExpoAppDelegate: ExpoAppDelegate' in app_delegate
assert '@UIApplicationDelegateAdaptor(MagpieExpoAppDelegate.self)' in app
assert 'OmniShell()' in app and '.modelContainer(for: Connection.self)' in app
for folder in ('MagpieOmni', 'Packages', 'SharedTaskUI', 'TaskIsland', 'MagpieOmniTests'):
    for path in (root/folder).rglob('*.swift'):
        assert not re.search(r'\b(?:Web[K]it|WKWeb[V]iew|WKWebsiteDataStore|OfficialWebView|BrowserSession|observeBrowser)\b', path.read_text('utf-8-sig')), path
transport = (feature / 'Connection/T3PinnedTransport.swift').read_text('utf-8')
fp = (core / 'Sources/T3MobileCore/Fingerprint.swift').read_text('utf-8')
for step in ('u.scheme == "https"', 'parts.scheme == "https"', 'parts.scheme = "wss"', 'session.webSocketTask(with: request)',
             'URLSession(configuration: c, delegate: self', 'let leaf = chain.first', 'Fingerprint.certificatePin(SecCertificateCopyData(leaf)',
             'return actual == fingerprint', '.cancelAuthenticationChallenge', 'willPerformHTTPRedirection'):
    assert step in transport, step
assert re.search(r'willPerformHTTPRedirection[^{}]+\{\s*completionHandler\(nil\)\s*\}', transport)
for step in ('from <= now, now < until', 'actual == expected', 'rawPoint.count == 65', 'rawPoint.first == 4', 'SHA256.hash(data: data)'):
    assert step in fp, step
swift = (core / 'Sources/T3MobileCore/T3Methods.swift').read_text('utf-8')
methods = dict(re.findall(r'case (\w+) = "([\w.]+)"', swift))
host = (root / 'hosts/t3-mobile-link/lib/t3-proxy.mjs').read_text('utf-8')
groups = re.findall(r'case ([.,\s\w]+): return (true|actions && terminal|actions)\n', swift)
all_host = set()
for name, requirement in [('readRpc', 'true'), ('writeRpc', 'actions'), ('terminalRpc', 'actions && terminal')]:
    section = re.search(r'const ' + name + r' = new Set\(\[(.*?)\]\)', host, re.S).group(1)
    allowed = set(re.findall(r'"([\w.]+)"', section))
    assert {methods[k] for cases, expr in groups if expr == requirement for k in re.findall(r'\.(\w+)', cases)} == allowed, name
    all_host |= allowed
assert all_host == set(methods.values())
sources = json.loads((root / 'upstream/LOCK.json').read_text())['sources']
assert len(sources) == 4 and all(s['url'] == 'https://github.com/' + s['repository'] for s in sources)
print(f'Magpie original tabs + official T3 container; {len(methods)} retained pinned-host RPC methods with matching permissions')
print('T3 and DSH HTTPS/WSS leaf SPKI and redirect gates passed; ATS arbitrary-loads only; 4 public upstream sources')

# Trace the actual compact MorePage, primary and Fleet entries, including nested detail links.
loop = root / 'MagpieOmni/Features/Loop'
tabs = (root / 'MagpieOmni/App/MainTabView.swift').read_text('utf-8')
more_page = (root / 'MagpieOmni/Features/More/MoreView.swift').read_text('utf-8')
fleet = (root / 'MagpieOmni/App/FleetPanel.swift').read_text('utf-8')
assert 'case .loop: LoopCenterView()' in tabs and 'case .loop: AppPage.loop.destination' in more_page
assert 'LoopCenterView()' in fleet and 'LoopNodeStatus(' in fleet
assert 'defaultPinned: [AppPage] = [.agents, .usage, .routing, .sessions]' in tabs
loop_views = {p.stem: p.read_text('utf-8') for p in (loop / 'Views').glob('*.swift')}
required = {'LoopCenterView', 'LoopWorkflowStageCard', 'LoopDecisionsList', 'LoopPRList', 'LoopPRDetailView',
            'LoopDeploymentsSection', 'LoopLessonsAndDigestsSection', 'LoopEndpointSheet', 'LoopWorkflowsSection', 'LoopWorkflowDetailView', 'LoopAutoRoutingSection'}
assert required <= loop_views.keys(), required - loop_views.keys()
reachable = {'LoopCenterView'}
while True:
    linked = {dest for src in reachable for dest in loop_views if re.search(r'\b' + dest + r'\s*\(', loop_views[src])}
    if linked <= reachable:
        break
    reachable |= linked
assert reachable == loop_views.keys(), loop_views.keys() - reachable
swift_files = list(loop.rglob('*.swift'))
loop_code = '\n'.join(p.read_text('utf-8') for p in swift_files)
assert not re.search(r'\b(?:Web[K]it|WKWeb[V]iew|SwiftData|AppStorage)\b', loop_code)
models = (loop / 'LoopModels.swift').read_text('utf-8')
fields = re.search(r'struct LoopEndpointConfig:[^{]+\{([^}]+)\}', models).group(1)
assert re.findall(r'\b(?:var|let) (\w+):', fields) == ['id', 'name', 'role', 'url']
store = (loop / 'LoopStore.swift').read_text('utf-8')
for operation in ('read', 'save', 'delete'):
    assert 'KeychainStore.' + operation + '(' in store
assert 'var prefix = "loop."' in store and 'LoopDeviceCredentials(prefix: "loop.write.")' in store
assert 'let writer = writeCredentials.read(node.id)' in store and 'endpoint: node, token: writer' in store
assert 'loop.write.' not in fields and 'writeCredentials.delete(node.id)' in store
writes = re.findall(r'defaults\.set\((.+)$', loop_code, re.M)
assert set(writes) == {'role.rawValue, forKey: Self.selectionKey)', 'metadata, forKey: Self.nodesKey)',
                       'try JSONEncoder().encode(updated), forKey: Self.nodesKey)'}
assert 'let metadata = try JSONEncoder().encode(updated)' in store
api = (loop / 'LoopAPIClient.swift').read_text('utf-8')
assert re.search(r'willPerformHTTPRedirection[^{}]+\{\s*completionHandler\(nil\)\s*\}', api)
assert 'delegate: LoopRedirectGuard()' in api and '"Last-Event-ID"' in api
fixture = json.loads((root / 'MagpieOmniTests/LoopSnapshotV2.json').read_text('utf-8'))
assert fixture['schemaVersion'] == 2 and set(fixture['routing']) == {'orchestration', 'hard', 'medium', 'fast'}
assert all(fixture[k] for k in ('decisions','prs','reviews','deployments','lessons','promotionCandidates','digests'))
print(f'Loop v2: {len(reachable)} reachable view files, {len(swift_files)} native feature files; metadata-only defaults / Keychain and no-redirect checks passed')

shared = (root/'MagpieOmni/Core/Unified/OmniVoiceDictation.swift').read_text('utf-8')
assert 'requiresOnDeviceRecognition = true' in shared and 'supportsOnDeviceRecognition' in shared
assert 'OmniVoiceButton(' in (root/'MagpieOmni/Features/DSH/Views/Composer.swift').read_text('utf-8')
dictation_bridge = (feature/'RNBridge/MagpieDictationBridgeAdapter.swift').read_text('utf-8')
assert 'private let speech = LocalDictation()' in dictation_bridge
assert 'freshGestureAfterPermissions: true' in dictation_bridge
assert 'state.permissions.actions, !state.permissions.readOnly' in rn_bridge
assert 'func cancelAll()' in dictation_bridge and 'self.revision == active' in dictation_bridge
assert 'dictation.cancelAll()' in rn_bridge
voice_bridge = (root/'hosts/t3-mobile-link/lib/mobile-voice.mjs').read_text('utf-8')
assert 'insertDraft' in voice_bridge and 'final' in voice_bridge
assert 'OmniVoiceInput(' in loop_views['LoopWorkflowsSection']
island = (root/'TaskIsland/TaskIsland.swift').read_text('utf-8')
assert '@main struct OmniTaskIslandBundle: WidgetBundle' in island and all(w+'()' in island for w in ('DSHTaskIsland','OmniLoopIsland'))
assert 'struct OmniLoopAttributes: ActivityAttributes' in (root/'SharedTaskUI/OmniLoopAttributes.swift').read_text('utf-8')
assert 'OmniLoopLink(url: url)' in shell and 'Activity.request' in (loop/'LoopLiveActivity.swift').read_text('utf-8')
import sys
from unittest.mock import Mock
sys.path.insert(0,str(root/'automation/omni-loop'))
from magpie_brain import MemoryIsolationError, sync_shared_memory_entries
project = Mock()
for source, kind in [('archive/LESSONS.md','knowledge'),('auto','lesson'),('auto','promotionCandidate'),('auto','retrospective')]:
    try:
        sync_shared_memory_entries([dict(source=source,type=kind,scope='cross-project',text='fixture')],
                                   authorize=lambda _:True,project=project)
    except MemoryIsolationError: pass
    else: raise AssertionError('repository lessons crossed the Magpie memory boundary')
project.assert_not_called()
print('M5E: shared offline voice, dual activity bundle, detail links and four denied memory projections verified')

# Verify production call sites as well as the standalone testable helpers.
app_sources = {p.stem: p.read_text('utf-8') for p in (root/'MagpieOmni').rglob('*.swift')}
for component, clients in {
    'WindowedHistorySlice': ['ConversationView', 'LoopDecisionsList', 'LoopPRDetailView'],
    'FastReconnectPolicy': ['LoopStore', 'LinkSession', 'T3DomainStore'],
    'StreamBatchCoalescer': ['LoopStore', 'LinkSession', 'T3DomainStore'],
    'OmniRenderCache': ['MarkdownView'],
    'OmniSnapshotPreview': ['LoopStore', 'DSHDomainStore', 'T3DomainStore'],
}.items():
    for client in clients:
        assert component in app_sources[client], (client, component)
for client in ['ConversationView', 'SessionListView', 'LoopCenterView', 'LoopPRDetailView']:
    assert re.search(r'\b(?:List|LazyVStack)\s*[({]', app_sources[client]), client
preview = app_sources['OmniSnapshotCache']
fields = re.findall(r'^    let (\w+): ([\w]+)$', preview.split('final class OmniSnapshotCache')[0], re.M)
assert fields == [('kind', 'Kind'), ('fingerprint', 'UInt64'), ('active', 'Bool')], fields
for term in ['.atomic', '.completeFileProtectionUntilFirstUserAuthentication', 'maxFiles', 'maxBytes', 'rowLimit', 'SHA256.hash']:
    assert term in preview, term
for client, feature in [('RoutingStageView', 'flight.pose'), ('LoopCenterView', 'LoopWorkflowStageCard'), ('LoopDecisionsList', 'MagpiePulseDot')]:
    assert feature in app_sources[client], (client, feature)
cursor = app_sources['T3SubscriptionCursor']
for field in ('afterSequence', 'requestCompletionMarker'):
    assert f'fields["{field}"]' in cursor, field
for site in ('shellCursor.configure(&fields)', 'threadCursor.configure(&fields)',
             'shellCursor.install(value["snapshot"]["snapshotSequence"])', 'threadCursor.install(item["snapshotSequence"])'):
    assert site in app_sources['T3DomainStore'], site
assert 'bench-omni.py --assert-budget' in (root/'.github/workflows/ci.yml').read_text()
print('M5F: render/stream/window call sites, closed preview schema, native lists and animation entry points verified')

# Unified settings remain reachable without a Magpie connection; no separate settings toolbar route.
settings = (root/'MagpieOmni/Features/Settings/SettingsView.swift').read_text('utf-8')
for symbol in ('SettingsConnectionsSectionView', 'SettingsT3PreferencesSectionView', 'SettingsClientNavigationSectionView',
               'T3PairingView()', 'LoopEndpointSheet(', 'ConnectionListView()', 'T3DomainStore.self', 'UnifiedFleetStore.self'):
    assert symbol in settings, symbol
assert 'case .settings: ServerNavigationRoot { SettingsView() }' in tabs
assert 't3.rnInitialProps' in settings and 'T3SettingsView()' in settings
assert 't3.defaultInteractionMode' not in settings and 't3.terminalColumns' not in settings
assert 'if app.isConnected' not in root_view.split('#if DEBUG')[0]
for page in ('Agents/AgentsView.swift', 'Usage/UsageView.swift', 'Routing/RoutingView.swift', 'More/MoreView.swift'):
    assert 'FleetToolbarButton()' not in (root/'MagpieOmni/Features'/page).read_text('utf-8'), page
assert 'Button(action: openFleetPanel)' in settings and 'Button(action: openLoopCenter)' in settings and 'LoopCenterView()' in shell
lock = json.loads((root/'upstream/LOCK.json').read_text('utf-8'))
assert any(x.get('repository') == 'given33/t3code-mobile-open' for x in lock['importedSources'])
print('Original five slots, unified settings, Fleet and Loop settings entries verified')

# A trailing anchor takes the trailing edge itself. Subtracting the child width
# here displaced every user bubble by a second full bubble width.
bubble = app_sources['ConversationView'].split('struct BubbleRow: Layout', 1)[1].split('\n}', 1)[0]
assert re.search(r'\.place\(at:\s*CGPoint\(x:\s*bounds\.maxX,\s*y:\s*bounds\.minY\),\s*anchor:\s*\.topTrailing\b', bubble), 'BubbleRow trailing placement'
for name, source in app_sources.items():
    assert not re.search(r'\b(?:PlaceholderView|MagpieGlassSurface|magpieGlass)\b', source), (name, 'retired design API')
print('M5G: trailing bubble anchor and retired design APIs verified')
# R95: navigation roots must respect the single parent stack in More.
agents_root = (root/'MagpieOmni/Features/Agents/AgentsView.swift').read_text('utf-8')
assert re.search(r'if embedded\s*\{\s*pageContent\s*\}\s*else\s*\{\s*NavigationStack\(path: \$navPath\)', agents_root), 'Agents embedded navigation guard'
assert 'ServerSwitcherSheet()' not in agents_root and 'showingServers' not in agents_root
assert 'app.showingServerSwitcher = true' in agents_root
for relative in ('Providers/ProvidersView.swift', 'Library/LibraryView.swift', 'Loop/Views/LoopCenterView.swift',
                 'Routing/RoutingView.swift', 'Groups/GroupsView.swift', 'Gateway/GatewayView.swift',
                 'Usage/UsageView.swift', 'Masking/MaskingView.swift', 'Plugins/PluginsView.swift',
                 'Settings/SettingsView.swift', 'About/AboutView.swift', 'T3Code/Views/T3RootView.swift'):
    assert 'MagpieNavigationContainer {' in (root/'MagpieOmni/Features'/relative).read_text('utf-8'), relative
assert 'NavigationStack {' not in (root/'MagpieOmni/Features/Providers/ProvidersView.swift').read_text('utf-8')
assert '.sheet(isPresented: $app.showingServerSwitcher) { ServerSwitcherSheet() }' in shell
assert '.id(app.activeID)' not in shell and 'magpieZoomDestination' not in more_page
assert '.onChange(of: app.activeID)' in more_page
server_root = tabs.split('private struct ServerNavigationRoot', 1)[1].split('extension EnvironmentValues', 1)[0]
assert 'content().id(app.activeID)' not in tabs
assert re.search(r'NavigationStack\(path: \$navPath\)\s*\{\s*content\(\)\s*\.environment\([^\n]+\)\s*\.id\(app.activeID\)\s*\}', server_root)
assert '.onChange(of: app.activeID)' in server_root and 'navPath = NavigationPath()' in server_root
assert 'presentedActiveID' in app_sources['ServerSwitcherSheet'] and 'MagpiePressableStyle()' not in app_sources['ServerSwitcherSheet']
assert '.toolbar(.hidden, for: .tabBar)' in tabs and '.ultraThinMaterial, in: Capsule()' in tabs
print('R95: embedded page roots and stable server switcher host verified')
