import XCTest
@testable import T3MobileCore

final class T3MethodsTests: XCTestCase {
    func testEveryAuditedMethodHasTheExpectedPermissionForAllDeviceModes() throws {
        let read: Set<String> = [
            "vcs.refreshStatus",
            "vcs.refreshBranch",
            "vcs.listRefs",
            "review.getBranchCommits",
            "review.getDiffPreview",
            "review.getDiffFileContents",
            "projects.readFile",
            "projects.listIgnoredFiles",
            "projects.searchContents",
            "workspace.taskFolder",
            "workspace.listFolders",
            "filesystem.getMetadata",
            "server.discoverSourceControl",
            "server.reportClientActivity",
            "preview.list",
            "subscribePreviewEvents",
            "subscribeDiscoveredLocalServers",
            "device.list",
            "device.detail",
            "subscribeDeviceState",

            "orchestration.getTurnDiff",
            "orchestration.getFullThreadDiff",
            "orchestration.searchThreads",
            "orchestration.searchThread",
            "orchestration.searchThreadStream",
            "orchestration.getArchivedShellSnapshot",
            "orchestration.getThreadFamily",
            "orchestration.getThreadTitles",
            "orchestration.getThreadLinkMetadata",
            "orchestration.getWorktreeThreadIds",
            "orchestration.getOlderSettledThreads",
            "orchestration.getThreadProjection",
            "orchestration.getWorkflowScript",
            "orchestration.getNativeChildWork",
            "orchestration.getTurnItem",
            "orchestration.subscribeShell",
            "orchestration.subscribeThread",
            "orchestration.subscribeCommandOutput",
            "orchestration.subscribePromptSuggestion",
            "server.getConfig",
            "server.getSettings",
            "server.probe",
            "subscribeServerConfig",
            "subscribeServerLifecycle",
            "projects.listEntries",
            "projects.searchEntries",
            "subscribeVcsStatus",
            "subscribeVcsBranch",
            "scheduledTasks.subscribe",
            "server.getNpmRelease",
            "server.getProviderRuntimeModeLimits",
            "server.getStorageCleanupReport",
            "server.getDatabaseStorage",
            "server.getUsageSummary",
            "server.getHostResources",
            "server.getProcessResourceHistory",
            "server.getResourceTelemetryHistory",
            "subscribeResourceTelemetry",
            "workflows.subscribe",
            "workflows.counts",
            "workflows.get",
            "workflows.about",
            "workflows.getDefinition",
            "peerLinks.names",
            "peerLinks.list",
            "peerLinks.threadHistoryPage",
            "threadHandoff.options",
            "pullRequests.list",
            "pullRequests.listStats",
            "pullRequests.filterOptions",
            "pullRequests.summary",
            "pullRequests.routing",
            "pullRequests.routingIdentity",
            "pullRequests.stack",
            "pullRequests.linkedThreads",
            "pullRequests.detail",
            "pullRequests.preview",
            "pullRequests.checks",
            "pullRequests.activity",
            "pullRequests.reviewGuide",
            "pullRequests.threadComments",
            "pullRequests.diffFileContents",
            "pullRequests.filesViewed",
            "pullRequests.changeBreakdown",
            "pullRequests.subscribeRefreshes",
            "pullRequests.subscribeLinkedThreadRefreshes",
            "pullRequests.reviewerCandidates",
            "pullRequests.labelCandidates",
            "issues.list",
            "issues.detail",
            "issues.comments",
            "issues.templates",
            "issues.candidates",
            "issues.linkedThreads",
            "issueTrackers.list",
        ]
        let write: Set<String> = [
            "vcs.switchRef",
            "threadHandoff.start",
            "threadHandoff.cancel",
            "threadHandoff.adopt",
            "vcs.createRef",
            "vcs.pull",
            "vcs.init",
            "vcs.createWorktree",
            "vcs.removeWorktree",
            "worktreeSetup.cancel",
            "git.runStackedAction",
            "git.resolvePullRequest",
            "git.preparePullRequestThread",
            "pullRequests.comment",
            "pullRequests.replyToThread",
            "pullRequests.setThreadResolution",
            "pullRequests.setFilesViewed",
            "pullRequests.runAction",
            "pullRequests.generateReviewGuide",
            "pullRequests.invalidate",
            "issues.comment",
            "issues.setState",
            "preview.open",
            "preview.close",
            "preview.resize",

            "scheduledTasks.upsert",
            "scheduledTasks.setEnabled",
            "scheduledTasks.delete",
            "scheduledTasks.runNow",
            "orchestration.dispatchCommand",
            "orchestration.launchThread",
            "orchestration.forceStopThread",
            "orchestration.stopWorkflow",
            "assets.createUrl",
            "assets.persistChatAttachments",
            "attachments.createUploadUrl",
            "attachments.delete",
            "projects.ensureScratch",
            "projects.createNew",
            "projects.createFromThread",
            "projects.mutate",
        ]
        let terminalMethods: Set<String> = [
            "terminal.open",
            "terminal.attach",
            "terminal.observe",
            "terminal.write",
            "terminal.resize",
            "terminal.clear",
            "terminal.close",
            "subscribeTerminalMetadata",
        ]
        XCTAssertEqual(Set(T3Method.allCases.map(\.rawValue)), read.union(write).union(terminalMethods))
        XCTAssertTrue(read.isDisjoint(with: write))
        XCTAssertTrue(read.union(write).isDisjoint(with: terminalMethods))
        for method in T3Method.allCases {
            let encoded = try JSONEncoder().encode(method)
            XCTAssertEqual(try JSONDecoder().decode(T3Method.self, from: encoded), method)
            XCTAssertEqual(try JSONDecoder().decode(String.self, from: encoded), method.rawValue)
        }
        for actions in [false, true] {
            for terminal in [false, true] {
                for method in T3Method.allCases {
                    let expected = read.contains(method.rawValue) ||
                        (actions && (write.contains(method.rawValue) ||
                                     (terminal && terminalMethods.contains(method.rawValue))))
                    XCTAssertEqual(method.permitted(actions: actions, terminal: terminal), expected,
                                   "\(method.rawValue) actions=\(actions) terminal=\(terminal)")
                }
            }
        }
        for forbidden in ["server.setConfig", "plugins.install", "secrets.read", "scheduledTasks.unknown"] {
            XCTAssertNil(T3Method(rawValue: forbidden))
        }
    }
}
