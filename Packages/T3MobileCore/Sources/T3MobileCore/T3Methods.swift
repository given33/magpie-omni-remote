public enum T3Method: String, Codable, CaseIterable, Sendable {
    case vcsRefreshStatus = "vcs.refreshStatus"
    case vcsRefreshBranch = "vcs.refreshBranch"
    case vcsListRefs = "vcs.listRefs"
    case reviewGetBranchCommits = "review.getBranchCommits"
    case reviewGetDiffPreview = "review.getDiffPreview"
    case reviewGetDiffFileContents = "review.getDiffFileContents"
    case projectsReadFile = "projects.readFile"
    case projectsListIgnoredFiles = "projects.listIgnoredFiles"
    case projectsSearchContents = "projects.searchContents"
    case workspaceTaskFolder = "workspace.taskFolder"
    case workspaceListFolders = "workspace.listFolders"
    case filesystemGetMetadata = "filesystem.getMetadata"
    case serverDiscoverSourceControl = "server.discoverSourceControl"
    case serverReportClientActivity = "server.reportClientActivity"
    case previewList = "preview.list"
    case subscribePreviewEvents = "subscribePreviewEvents"
    case subscribeDiscoveredLocalServers = "subscribeDiscoveredLocalServers"
    case deviceList = "device.list"
    case deviceDetail = "device.detail"
    case subscribeDeviceState = "subscribeDeviceState"
    case vcsSwitchRef = "vcs.switchRef"
    case vcsCreateRef = "vcs.createRef"
    case vcsPull = "vcs.pull"
    case vcsInit = "vcs.init"
    case vcsCreateWorktree = "vcs.createWorktree"
    case vcsRemoveWorktree = "vcs.removeWorktree"
    case worktreeSetupCancel = "worktreeSetup.cancel"
    case gitRunStackedAction = "git.runStackedAction"
    case gitResolvePullRequest = "git.resolvePullRequest"
    case gitPreparePullRequestThread = "git.preparePullRequestThread"
    case pullRequestsComment = "pullRequests.comment"
    case pullRequestsReplyToThread = "pullRequests.replyToThread"
    case pullRequestsSetThreadResolution = "pullRequests.setThreadResolution"
    case pullRequestsSetFilesViewed = "pullRequests.setFilesViewed"
    case pullRequestsRunAction = "pullRequests.runAction"
    case pullRequestsGenerateReviewGuide = "pullRequests.generateReviewGuide"
    case pullRequestsInvalidate = "pullRequests.invalidate"
    case issuesComment = "issues.comment"
    case issuesSetState = "issues.setState"
    case previewOpen = "preview.open"
    case previewClose = "preview.close"
    case previewResize = "preview.resize"

    case orchestrationGetTurnDiff = "orchestration.getTurnDiff"
    case orchestrationGetFullThreadDiff = "orchestration.getFullThreadDiff"
    case orchestrationSearchThreads = "orchestration.searchThreads"
    case orchestrationSearchThread = "orchestration.searchThread"
    case orchestrationSearchThreadStream = "orchestration.searchThreadStream"
    case orchestrationGetArchivedShellSnapshot = "orchestration.getArchivedShellSnapshot"
    case orchestrationGetThreadFamily = "orchestration.getThreadFamily"
    case orchestrationGetThreadTitles = "orchestration.getThreadTitles"
    case orchestrationGetThreadLinkMetadata = "orchestration.getThreadLinkMetadata"
    case orchestrationGetWorktreeThreadIds = "orchestration.getWorktreeThreadIds"
    case orchestrationGetOlderSettledThreads = "orchestration.getOlderSettledThreads"
    case orchestrationGetThreadProjection = "orchestration.getThreadProjection"
    case orchestrationGetWorkflowScript = "orchestration.getWorkflowScript"
    case orchestrationGetNativeChildWork = "orchestration.getNativeChildWork"
    case orchestrationGetTurnItem = "orchestration.getTurnItem"
    case orchestrationSubscribeShell = "orchestration.subscribeShell"
    case orchestrationSubscribeThread = "orchestration.subscribeThread"
    case orchestrationSubscribeCommandOutput = "orchestration.subscribeCommandOutput"
    case orchestrationSubscribePromptSuggestion = "orchestration.subscribePromptSuggestion"
    case serverGetConfig = "server.getConfig"
    case serverGetSettings = "server.getSettings"
    case serverProbe = "server.probe"
    case subscribeServerConfig = "subscribeServerConfig"
    case subscribeServerLifecycle = "subscribeServerLifecycle"
    case projectsListEntries = "projects.listEntries"
    case projectsSearchEntries = "projects.searchEntries"
    case subscribeVcsStatus = "subscribeVcsStatus"
    case subscribeVcsBranch = "subscribeVcsBranch"
    case scheduledTasksSubscribe = "scheduledTasks.subscribe"
    case serverGetNpmRelease = "server.getNpmRelease"
    case serverGetProviderRuntimeModeLimits = "server.getProviderRuntimeModeLimits"
    case serverGetStorageCleanupReport = "server.getStorageCleanupReport"
    case serverGetDatabaseStorage = "server.getDatabaseStorage"
    case serverGetUsageSummary = "server.getUsageSummary"
    case serverGetHostResources = "server.getHostResources"
    case serverGetProcessResourceHistory = "server.getProcessResourceHistory"
    case serverGetResourceTelemetryHistory = "server.getResourceTelemetryHistory"
    case subscribeResourceTelemetry = "subscribeResourceTelemetry"
    case workflowsSubscribe = "workflows.subscribe"
    case workflowsCounts = "workflows.counts"
    case workflowsGet = "workflows.get"
    case workflowsAbout = "workflows.about"
    case workflowsGetDefinition = "workflows.getDefinition"
    case peerLinksNames = "peerLinks.names"
    case peerLinksList = "peerLinks.list"
    case peerLinksMirroredCatalog = "peerLinks.mirroredCatalog"
    case peerLinksMirroredThread = "peerLinks.mirroredThread"
    case peerLinksSubscribeThread = "peerLinks.subscribeThread"
    case peerLinksThreadItem = "peerLinks.threadItem"
    case peerLinksThreadHistoryPage = "peerLinks.threadHistoryPage"
    case threadHandoffOptions = "threadHandoff.options"
    case threadHandoffStart = "threadHandoff.start"
    case threadHandoffCancel = "threadHandoff.cancel"
    case threadHandoffAdopt = "threadHandoff.adopt"
    case pullRequestsList = "pullRequests.list"
    case pullRequestsListStats = "pullRequests.listStats"
    case pullRequestsFilterOptions = "pullRequests.filterOptions"
    case pullRequestsSummary = "pullRequests.summary"
    case pullRequestsRouting = "pullRequests.routing"
    case pullRequestsRoutingIdentity = "pullRequests.routingIdentity"
    case pullRequestsStack = "pullRequests.stack"
    case pullRequestsLinkedThreads = "pullRequests.linkedThreads"
    case pullRequestsDetail = "pullRequests.detail"
    case pullRequestsPreview = "pullRequests.preview"
    case pullRequestsChecks = "pullRequests.checks"
    case pullRequestsActivity = "pullRequests.activity"
    case pullRequestsReviewGuide = "pullRequests.reviewGuide"
    case pullRequestsThreadComments = "pullRequests.threadComments"
    case pullRequestsDiffFileContents = "pullRequests.diffFileContents"
    case pullRequestsFilesViewed = "pullRequests.filesViewed"
    case pullRequestsChangeBreakdown = "pullRequests.changeBreakdown"
    case pullRequestsSubscribeRefreshes = "pullRequests.subscribeRefreshes"
    case pullRequestsSubscribeLinkedThreadRefreshes = "pullRequests.subscribeLinkedThreadRefreshes"
    case pullRequestsReviewerCandidates = "pullRequests.reviewerCandidates"
    case pullRequestsLabelCandidates = "pullRequests.labelCandidates"
    case issuesList = "issues.list"
    case issuesDetail = "issues.detail"
    case issuesComments = "issues.comments"
    case issuesTemplates = "issues.templates"
    case issuesCandidates = "issues.candidates"
    case issuesLinkedThreads = "issues.linkedThreads"
    case issueTrackersList = "issueTrackers.list"
    case scheduledTasksUpsert = "scheduledTasks.upsert"
    case scheduledTasksSetEnabled = "scheduledTasks.setEnabled"
    case scheduledTasksDelete = "scheduledTasks.delete"
    case scheduledTasksRunNow = "scheduledTasks.runNow"
    case orchestrationDispatchCommand = "orchestration.dispatchCommand"
    case orchestrationLaunchThread = "orchestration.launchThread"
    case orchestrationForceStopThread = "orchestration.forceStopThread"
    case orchestrationStopWorkflow = "orchestration.stopWorkflow"
    case assetsCreateUrl = "assets.createUrl"
    case assetsPersistChatAttachments = "assets.persistChatAttachments"
    case attachmentsCreateUploadUrl = "attachments.createUploadUrl"
    case attachmentsDelete = "attachments.delete"
    case projectsEnsureScratch = "projects.ensureScratch"
    case projectsCreateNew = "projects.createNew"
    case projectsCreateFromThread = "projects.createFromThread"
    case projectsMutate = "projects.mutate"
    case terminalOpen = "terminal.open"
    case terminalAttach = "terminal.attach"
    case terminalObserve = "terminal.observe"
    case terminalWrite = "terminal.write"
    case terminalResize = "terminal.resize"
    case terminalClear = "terminal.clear"
    case terminalClose = "terminal.close"
    case subscribeTerminalMetadata = "subscribeTerminalMetadata"
    public func permitted(actions: Bool, terminal: Bool) -> Bool {
        switch self {
        case .vcsRefreshStatus,
             .vcsRefreshBranch,
             .vcsListRefs,
             .reviewGetBranchCommits,
             .reviewGetDiffPreview,
             .reviewGetDiffFileContents,
             .projectsReadFile,
             .projectsListIgnoredFiles,
             .projectsSearchContents,
             .workspaceTaskFolder,
             .workspaceListFolders,
             .filesystemGetMetadata,
             .serverDiscoverSourceControl,
             .serverReportClientActivity,
             .previewList,
             .subscribePreviewEvents,
             .subscribeDiscoveredLocalServers,
             .deviceList,
             .deviceDetail,
             .subscribeDeviceState,
             .orchestrationGetTurnDiff,
             .orchestrationGetFullThreadDiff,
             .orchestrationSearchThreads,
             .orchestrationSearchThread,
             .orchestrationSearchThreadStream,
             .orchestrationGetArchivedShellSnapshot,
             .orchestrationGetThreadFamily,
             .orchestrationGetThreadTitles,
             .orchestrationGetThreadLinkMetadata,
             .orchestrationGetWorktreeThreadIds,
             .orchestrationGetOlderSettledThreads,
             .orchestrationGetThreadProjection,
             .orchestrationGetWorkflowScript,
             .orchestrationGetNativeChildWork,
             .orchestrationGetTurnItem,
             .orchestrationSubscribeShell,
             .orchestrationSubscribeThread,
             .orchestrationSubscribeCommandOutput,
             .orchestrationSubscribePromptSuggestion,
             .serverGetConfig,
             .serverGetSettings,
             .serverProbe,
             .subscribeServerConfig,
             .subscribeServerLifecycle,
             .projectsListEntries,
             .projectsSearchEntries,
             .subscribeVcsStatus,
             .subscribeVcsBranch,
             .scheduledTasksSubscribe,
             .serverGetNpmRelease,
             .serverGetProviderRuntimeModeLimits,
             .serverGetStorageCleanupReport,
             .serverGetDatabaseStorage,
             .serverGetUsageSummary,
             .serverGetHostResources,
             .serverGetProcessResourceHistory,
             .serverGetResourceTelemetryHistory,
             .subscribeResourceTelemetry,
             .workflowsSubscribe,
             .workflowsCounts,
             .workflowsGet,
             .workflowsAbout,
             .workflowsGetDefinition,
             .peerLinksNames,
             .peerLinksList,
             .peerLinksMirroredCatalog,
             .peerLinksMirroredThread,
             .peerLinksSubscribeThread,
             .peerLinksThreadItem,
             .peerLinksThreadHistoryPage,
             .threadHandoffOptions,
             .pullRequestsList,
             .pullRequestsListStats,
             .pullRequestsFilterOptions,
             .pullRequestsSummary,
             .pullRequestsRouting,
             .pullRequestsRoutingIdentity,
             .pullRequestsStack,
             .pullRequestsLinkedThreads,
             .pullRequestsDetail,
             .pullRequestsPreview,
             .pullRequestsChecks,
             .pullRequestsActivity,
             .pullRequestsReviewGuide,
             .pullRequestsThreadComments,
             .pullRequestsDiffFileContents,
             .pullRequestsFilesViewed,
             .pullRequestsChangeBreakdown,
             .pullRequestsSubscribeRefreshes,
             .pullRequestsSubscribeLinkedThreadRefreshes,
             .pullRequestsReviewerCandidates,
             .pullRequestsLabelCandidates,
             .issuesList,
             .issuesDetail,
             .issuesComments,
             .issuesTemplates,
             .issuesCandidates,
             .issuesLinkedThreads,
             .issueTrackersList: return true
        case .vcsSwitchRef,
             .threadHandoffStart,
             .threadHandoffCancel,
             .threadHandoffAdopt,
             .vcsCreateRef,
             .vcsPull,
             .vcsInit,
             .vcsCreateWorktree,
             .vcsRemoveWorktree,
             .worktreeSetupCancel,
             .gitRunStackedAction,
             .gitResolvePullRequest,
             .gitPreparePullRequestThread,
             .pullRequestsComment,
             .pullRequestsReplyToThread,
             .pullRequestsSetThreadResolution,
             .pullRequestsSetFilesViewed,
             .pullRequestsRunAction,
             .pullRequestsGenerateReviewGuide,
             .pullRequestsInvalidate,
             .issuesComment,
             .issuesSetState,
             .previewOpen,
             .previewClose,
             .previewResize,
             .scheduledTasksUpsert,
             .scheduledTasksSetEnabled,
             .scheduledTasksDelete,
             .scheduledTasksRunNow,
             .orchestrationDispatchCommand,
             .orchestrationLaunchThread,
             .orchestrationForceStopThread,
             .orchestrationStopWorkflow,
             .assetsCreateUrl,
             .assetsPersistChatAttachments,
             .attachmentsCreateUploadUrl,
             .attachmentsDelete,
             .projectsEnsureScratch,
             .projectsCreateNew,
             .projectsCreateFromThread,
             .projectsMutate: return actions
        case .terminalOpen,
             .terminalAttach,
             .terminalObserve,
             .terminalWrite,
             .terminalResize,
             .terminalClear,
             .terminalClose,
             .subscribeTerminalMetadata: return actions && terminal
        }
    }
}
