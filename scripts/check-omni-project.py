"""Check both local packages, the app graph, pinned transports and the mobile host contract."""
import json
import re
import runpy
from pathlib import Path

base = runpy.run_path(str(Path(__file__).with_name('check-dsh-project.py')))
root, targets = base['root'], base['targets']
for name in ('MagpieOmni', 'MagpieOmniTests'):
    assert {'package': 'T3MobileCore'} in targets[name]['dependencies']
core = root / 'Packages/T3MobileCore'
assert 'platforms: [.iOS(.v17), .macOS(.v13)]' in (core / 'Package.swift').read_text('utf-8')
feature = root / 'MagpieOmni/Features/T3Code'
shell = (root / 'MagpieOmni/App/OmniShell.swift').read_text('utf-8')
assert all(v + '()' in shell for v in ('RootView', 'DSHRootView', 'T3RootView'))
views = {p.stem: p.read_text('utf-8') for p in (feature / 'Views').glob('*.swift')}
found = {'T3RootView'}
while True:
    more = {v for k in found for v in views if re.search(r'\b' + v + r'\s*[({]', views[k])}
    if more <= found:
        break
    found |= more
assert found == set(views), sorted(set(views) - found)
assert len(found) >= 11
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
print(f'Magpie, DSH, T3 reachable; {len(found)} T3 view files; {len(methods)} pinned-host RPC methods with matching permissions')
print('T3 and DSH HTTPS/WSS leaf SPKI and redirect gates passed; ATS arbitrary-loads only; 4 public upstream sources')

# Trace the actual compact MorePage, primary and Fleet entries, including nested detail links.
loop = root / 'MagpieOmni/Features/Loop'
tabs = (root / 'MagpieOmni/App/MainTabView.swift').read_text('utf-8')
more_page = (root / 'MagpieOmni/Features/More/MoreView.swift').read_text('utf-8')
fleet = (root / 'MagpieOmni/App/FleetPanel.swift').read_text('utf-8')
assert 'case .loop: LoopCenterView()' in tabs and 'case .loop: AppPage.loop.destination' in more_page
assert 'LoopCenterView()' in fleet and 'LoopNodeStatus(' in fleet
assert 'defaultPinned: [AppPage] = [.agents, .sessions, .library, .providers]' in tabs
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
assert 'OmniVoiceInput(' in views['T3ComposerView'] and 'OmniVoiceInput(' in loop_views['LoopWorkflowsSection']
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
    'WindowedHistorySlice': ['ConversationView', 'T3ThreadDetailView', 'LoopDecisionsList', 'LoopPRDetailView'],
    'FastReconnectPolicy': ['LoopStore', 'LinkSession', 'T3DomainStore'],
    'StreamBatchCoalescer': ['LoopStore', 'LinkSession', 'T3DomainStore'],
    'OmniRenderCache': ['MarkdownView', 'T3DiffSheet'],
    'OmniSnapshotPreview': ['LoopStore', 'DSHDomainStore', 'T3DomainStore'],
}.items():
    for client in clients:
        assert component in app_sources[client], (client, component)
for client in ['ConversationView', 'SessionListView', 'T3ThreadDetailView', 'T3SidebarView', 'LoopCenterView', 'LoopPRDetailView']:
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

# A trailing anchor takes the trailing edge itself. Subtracting the child width
# here displaced every user bubble by a second full bubble width.
bubble = app_sources['ConversationView'].split('struct BubbleRow: Layout', 1)[1].split('\n}', 1)[0]
assert re.search(r'\.place\(at:\s*CGPoint\(x:\s*bounds\.maxX,\s*y:\s*bounds\.minY\),\s*anchor:\s*\.topTrailing\b', bubble), 'BubbleRow trailing placement'
for name, source in app_sources.items():
    assert not re.search(r'\b(?:PlaceholderView|MagpieGlassSurface|magpieGlass)\b', source), (name, 'retired design API')
print('M5G: trailing bubble anchor and retired design APIs verified')
