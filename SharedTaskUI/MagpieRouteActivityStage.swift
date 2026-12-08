import SwiftUI

/// 活动舞台只负责紧凑布局；虚线、飞鸟、曲线、Logo 均调用迁入的原版组件。
/// 使用确定的几何锚点，首次 Widget 快照无需等待 onPreferenceChange 才能出现连线。
struct MagpieRouteActivityStage: View {
    let state: MagpieRouteTaskAttributes.ContentState
    var palette: MagpieAnimationPalette = .standard
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accent: Color { MagpieRouteBrand.color(hex: state.accentHex) }
    private var provider: Color { MagpieRouteBrand.color(hex: state.providerColor, fallback: accent) }

    var body: some View {
        GeometryReader { geometry in
            let layout = anchors(width: geometry.size.width)
            let flights = RoutingStageFliers.makeFlights(
                anchors: layout, colors: ["agent-0": accent], accent: provider, chosenAccountIndex: state.hasChosenAccount ? 0 : nil
            )
            ZStack(alignment: .topLeading) {
                RoutingStageWires(anchors: layout, colors: ["agent-0": accent], accent: provider,
                                  chosenAccountIndex: state.hasChosenAccount ? 0 : nil, animated: false, palette: palette,
                                  snapshotPhase: state.safeFlightPhase)
                if let rect = layout["agent-0"] {
                    node(state.agentName, subtitle: "Agent", tint: accent)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                }
                if let rect = layout["hub"] {
                    MagpieLogoView(size: 28, showText: false, isAnimated: state.isRoutingActive && !reduceMotion,
                                   palette: palette, snapshotPhase: state.safeFlightPhase, usesVectorLogo: true)
                        .frame(width: rect.width, height: rect.height)
                        .background(palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.border, lineWidth: 0.5))
                        .position(x: rect.midX, y: rect.midY)
                }
                if let rect = layout["account-0"] {
                    node(state.chosenAccount, subtitle: String(localized: "命中"), tint: provider)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                }
                if let backup = state.backupAccount, let rect = layout["account-1"] {
                    node(backup, subtitle: String(localized: "备选"), tint: .secondary)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                }
                if state.isRoutingActive {
                    RoutingStageFliers(flights: flights, palette: palette,
                                       snapshotPhase: state.safeFlightPhase, birdScale: 0.44)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .frame(height: 86)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(state.agentName) → magpie → \(state.chosenAccount)")
    }

    private func node(_ title: String, subtitle: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(subtitle).font(.system(size: 9, weight: .medium)).foregroundStyle(tint)
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.feather)
                .lineLimit(1).minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 7)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(tint.opacity(0.3), lineWidth: 0.5))
    }

    private func anchors(width: CGFloat) -> [String: CGRect] {
        let width = max(width.isFinite ? width : 0, 1)
        let sourceWidth = min(76, width * 0.23)
        let accountWidth = min(102, width * 0.31)
        let hubSize = min(42, width * 0.14)
        let hubX = sourceWidth + (width - sourceWidth - accountWidth - hubSize) / 2
        let accountY: CGFloat = state.backupAccount == nil ? 25 : 3
        var result = [
            "agent-0": CGRect(x: 0, y: 24, width: sourceWidth, height: 36),
            "hub": CGRect(x: hubX, y: 21, width: hubSize, height: 42),
            "accounts": CGRect(x: width - accountWidth, y: 3, width: accountWidth, height: 80),
            "account-0": CGRect(x: width - accountWidth, y: accountY, width: accountWidth, height: 36)
        ]
        if state.backupAccount != nil {
            result["account-1"] = CGRect(x: width - accountWidth, y: 47, width: accountWidth, height: 36)
        }
        return result
    }
}
