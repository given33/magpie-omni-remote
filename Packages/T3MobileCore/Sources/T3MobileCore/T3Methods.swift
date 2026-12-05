public enum T3Method: String, Codable, CaseIterable, Sendable {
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
        case .orchestrationGetTurnDiff,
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
        case .scheduledTasksUpsert,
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
