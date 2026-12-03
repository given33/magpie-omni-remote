import Foundation
import Observation

/// 管理 What's New 的设备本地已读状态、自动延迟触发与手动回看。
/// 已读版本号仅保存于当前设备的 `UserDefaults`，不启用任何跨设备同步，保证每台设备升级后都能独立提示一次。
@Observable
@MainActor
final class WhatsNewStore {
    static let shared = WhatsNewStore()
    static let defaultStorageKey = "magpie_whats_new_last_seen_version"

    struct Presentation: Identifiable, Equatable, Sendable {
        enum Source: Equatable, Sendable {
            case automatic
            case manual
        }

        let id = UUID()
        let release: WhatsNewRelease
        let source: Source

        var showsCloseButton: Bool {
            source == .manual
        }
    }

    var activePresentation: Presentation?

    private let defaults: UserDefaults
    private let storageKey: String
    private let platform: WhatsNewPlatform
    private let currentVersionProvider: @Sendable () -> String
    private let forcePreviewProvider: @Sendable () -> Bool
    private let previewVersionProvider: @Sendable () -> String?
    private let releasesProvider: @Sendable () -> [WhatsNewRelease]

    private var hasEvaluatedAutomaticPresentation = false
    private var scheduledTask: Task<Void, Never>?

    init(
        defaults: UserDefaults = .standard,
        storageKey: String = WhatsNewStore.defaultStorageKey,
        platform: WhatsNewPlatform = .current,
        currentVersionProvider: @escaping @Sendable () -> String = WhatsNewStore.bundleShortVersion,
        forcePreviewProvider: @escaping @Sendable () -> Bool = WhatsNewStore.environmentForcePreview,
        previewVersionProvider: @escaping @Sendable () -> String? = WhatsNewStore.environmentPreviewVersion,
        releasesProvider: @escaping @Sendable () -> [WhatsNewRelease] = WhatsNewCatalog.allReleases
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.platform = platform
        self.currentVersionProvider = currentVersionProvider
        self.forcePreviewProvider = forcePreviewProvider
        self.previewVersionProvider = previewVersionProvider
        self.releasesProvider = releasesProvider
    }

    var effectiveVersion: String {
        WhatsNewCatalog.normalizeVersion(previewVersionProvider() ?? currentVersionProvider())
    }

    var lastSeenVersion: String? {
        get { defaults.string(forKey: storageKey) }
        set {
            if let newValue, !newValue.isEmpty {
                defaults.set(newValue, forKey: storageKey)
            } else {
                defaults.removeObject(forKey: storageKey)
            }
        }
    }

    var shouldAutoPresent: Bool {
        guard resolvedRelease() != nil else { return false }
        if forcePreviewProvider() {
            return true
        }
        guard !effectiveVersion.isEmpty else { return false }
        return lastSeenVersion != effectiveVersion
    }

    func resolvedRelease(for version: String? = nil) -> WhatsNewRelease? {
        WhatsNewCatalog.resolve(
            version: version ?? effectiveVersion,
            platform: platform,
            releases: releasesProvider()
        )
    }

    /// 在首屏就绪（引导/登录过渡完成后）延迟约 0.35–0.5s 触发，避免弹窗重叠。
    func scheduleAutomaticPresentationIfNeeded(
        isReady: Bool,
        delay: Duration = .milliseconds(450)
    ) {
        scheduledTask?.cancel()
        scheduledTask = nil

        guard isReady else { return }
        guard !hasEvaluatedAutomaticPresentation, activePresentation == nil else { return }

        guard shouldAutoPresent else {
            hasEvaluatedAutomaticPresentation = true
            return
        }

        scheduledTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            guard self.activePresentation == nil, self.shouldAutoPresent else {
                self.hasEvaluatedAutomaticPresentation = true
                return
            }
            guard let release = self.resolvedRelease() else {
                self.hasEvaluatedAutomaticPresentation = true
                return
            }
            self.hasEvaluatedAutomaticPresentation = true
            self.activePresentation = Presentation(release: release, source: .automatic)
        }
    }

    /// 从设置页或关于页手动回看更新介绍。
    func presentManually() {
        scheduledTask?.cancel()
        scheduledTask = nil
        guard let release = resolvedRelease() else { return }
        activePresentation = Presentation(release: release, source: .manual)
    }

    func markCurrentVersionSeen() {
        guard !effectiveVersion.isEmpty else { return }
        lastSeenVersion = effectiveVersion
    }

    func dismiss() {
        markCurrentVersionSeen()
        activePresentation = nil
    }

    func handleSheetDismissed() {
        markCurrentVersionSeen()
        activePresentation = nil
    }

    // MARK: - 环境与版本读取

    nonisolated static func bundleShortVersion() -> String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.2.0"
    }

    nonisolated static func environmentForcePreview() -> Bool {
        let env = ProcessInfo.processInfo.environment
        if let flag = env["MAGPIE_FORCE_WHATS_NEW"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           flag == "1" || flag == "true" || flag == "yes" {
            return true
        }
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-forceWhatsNew") || args.contains("--force-whats-new")
    }

    nonisolated static func environmentPreviewVersion() -> String? {
        let raw = ProcessInfo.processInfo.environment["MAGPIE_WHATS_NEW_VERSION"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw, !raw.isEmpty else { return nil }
        return raw
    }
}
