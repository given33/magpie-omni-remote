import Foundation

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
    case scheduledTasksListWebhookDeliveries = "scheduledTasks.listWebhookDeliveries"
    case scheduledTasksGetWebhookDelivery = "scheduledTasks.getWebhookDelivery"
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
    case scheduledTasksUpsert = "scheduledTasks.upsert"
    case scheduledTasksSetEnabled = "scheduledTasks.setEnabled"
    case scheduledTasksDelete = "scheduledTasks.delete"
    case scheduledTasksRunNow = "scheduledTasks.runNow"
    case scheduledTasksRotateWebhookToken = "scheduledTasks.rotateWebhookToken"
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
             .scheduledTasksListWebhookDeliveries,
             .scheduledTasksGetWebhookDelivery: return true
        case .orchestrationDispatchCommand,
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
             .projectsMutate,
             .scheduledTasksUpsert,
             .scheduledTasksSetEnabled,
             .scheduledTasksDelete,
             .scheduledTasksRunNow,
             .scheduledTasksRotateWebhookToken: return actions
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
