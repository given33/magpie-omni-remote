import SwiftUI
import UIKit
import XCTest
@testable import MagpieOmni

/// 对真实 magpie web 实例的集成验证。
/// 仅当设置 MAGPIE_TEST_URL / MAGPIE_TEST_KEY 环境变量时运行（凭据不进源码）。
final class LiveIntegrationTests: XCTestCase {
    func testFetchAndDecodeLiveState() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let urlString = env["MAGPIE_TEST_URL"], let key = env["MAGPIE_TEST_KEY"],
              let url = URL(string: urlString) else {
            throw XCTSkip("未设置 MAGPIE_TEST_URL / MAGPIE_TEST_KEY，跳过真实实例测试。")
        }
        let client = MagpieAPIClient(baseURL: url, key: key)
        try await client.signIn()
        let state = try await client.send(.get("/api/state"), as: StateDTO.self)
        XCTAssertFalse(state.agents.isEmpty, "应至少解析出一个 Agent")
        XCTAssertNotNil(state.options)
        // 展开第一个 Agent 的 model 字段选项，验证索引解析不越界。
        if let agent = state.agents.first, let field = agent.fields.first(where: { $0.key == "model" }) {
            let resolved = state.options(for: field)
            XCTAssertFalse(resolved.isEmpty, "model 字段应能展开出选项")
        }

        // 验证真实 magpie 实例的 `/api/settings` 与 `/api/update` 加载及全部设置面板渲染不闪退
        await MainActor.run {
            let app = AppModel()
            app.apply(state)
            let vm = SettingsViewModel()
            let host = UIHostingController(rootView: SettingsView().environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync()))
            host.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
            host.view.layoutIfNeeded()

            let ipadHost = UIHostingController(
                rootView: MainTabView()
                    .environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync())
                    .environment(\.horizontalSizeClass, .regular)
            )
            ipadHost.view.frame = CGRect(x: 0, y: 0, width: 1024, height: 1366)
            ipadHost.view.layoutIfNeeded()

            let proxiesHost = UIHostingController(rootView: ProxiesSheet(viewModel: vm).environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync()))
            proxiesHost.view.frame = CGRect(x: 0, y: 0, width: 402, height: 700)
            proxiesHost.view.layoutIfNeeded()

            let tuningHost = UIHostingController(rootView: SettingsAgentTuningSheet(viewModel: vm).environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync()))
            tuningHost.view.frame = CGRect(x: 0, y: 0, width: 402, height: 700)
            tuningHost.view.layoutIfNeeded()
        }

        let settingsVM = await MainActor.run { SettingsViewModel() }
        await settingsVM.load(client: client)
        await MainActor.run {
            XCTAssertNil(settingsVM.errorMessage, "读取真实 /api/settings 不应报错: \(settingsVM.errorMessage ?? "")")
            XCTAssertNotNil(settingsVM.settings, "应成功解析真实 SettingsDTO")
        }
    }
}