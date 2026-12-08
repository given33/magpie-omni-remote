import SwiftUI

// MARK: - 舞台虚线

struct RoutingStageAnchorKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

extension View {
    func routingStageAnchor(_ id: String) -> some View {
        background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: RoutingStageAnchorKey.self,
                    value: [id: geo.frame(in: .named("routing-stage"))]
                )
            }
        )
    }
}

struct RoutingStageWires: View {
    let anchors: [String: CGRect]
    let colors: [String: Color]
    let accent: Color
    let chosenAccountIndex: Int?
    let animated: Bool
    var palette: MagpieAnimationPalette = .standard
    var snapshotPhase: Double = 0

    var body: some View {
        if animated {
            MagpieThermalTimeline { date in
                // 对 dash 总长 (3 + 5 = 8) 取模，避免 timeIntervalSinceReferenceDate 过大导致浮点精度丢失、虚线不动
                let phase = -CGFloat((date.timeIntervalSinceReferenceDate * 18).truncatingRemainder(dividingBy: 8.0))
                canvas(phase: phase)
            }
        } else {
            canvas(phase: -CGFloat(MagpieRouteMath.unit(snapshotPhase)) * 8)
        }
    }

    private func canvas(phase: CGFloat) -> some View {
        Canvas { context, _ in
            guard !anchors.isEmpty else { return }
            let activeStyle = StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 5], dashPhase: phase)
            let idleStyle = StrokeStyle(lineWidth: 1, lineCap: .round)

            let hub = anchors["hub"]
            let accounts = anchors["accounts"]
            let agentKeys = anchors.keys
                .filter { $0.hasPrefix("agent-") }
                .sorted {
                    (Int($0.dropFirst("agent-".count)) ?? 0) < (Int($1.dropFirst("agent-".count)) ?? 0)
                }

            if let hub {
                for key in agentKeys {
                    guard let agent = anchors[key] else { continue }
                    let start = CGPoint(x: agent.maxX, y: agent.midY)
                    let end = CGPoint(x: hub.minX, y: hub.midY)
                    var path = Path()
                    path.move(to: start)
                    path.addCurve(
                        to: end,
                        control1: CGPoint(x: start.x + (end.x - start.x) * 0.45, y: start.y),
                        control2: CGPoint(x: start.x + (end.x - start.x) * 0.55, y: end.y)
                    )
                    context.stroke(path, with: .color(colors[key] ?? accent), style: activeStyle)
                }
            }

            guard let hub, let accounts else { return }
            let accountKeys = anchors.keys
                .filter { $0.hasPrefix("account-") }
                .sorted {
                    (Int($0.dropFirst("account-".count)) ?? 0) < (Int($1.dropFirst("account-".count)) ?? 0)
                }
            let chosenKey = chosenAccountIndex.map { "account-\($0)" }

            if accounts.minX < hub.midX {
                let laneX = accounts.minX - 14
                let lastY = accountKeys.compactMap { anchors[$0]?.midY }.max() ?? accounts.midY
                let chosenRow = chosenKey.flatMap { anchors[$0] }
                let chosenY = chosenRow?.midY ?? accounts.midY

                if !accountKeys.isEmpty {
                    // 先画主干：未命中部分用静态细实线，命中部分到 chosenY 用动画虚线
                    var baseTrunk = Path()
                    baseTrunk.move(to: CGPoint(x: hub.midX, y: hub.maxY))
                    baseTrunk.addCurve(
                        to: CGPoint(x: laneX, y: hub.maxY + 16),
                        control1: CGPoint(x: hub.midX, y: hub.maxY + 10),
                        control2: CGPoint(x: laneX, y: hub.maxY + 6)
                    )
                    baseTrunk.addLine(to: CGPoint(x: laneX, y: lastY))
                    context.stroke(baseTrunk, with: .color(palette.border), style: idleStyle)
                }

                var activeTrunk = Path()
                activeTrunk.move(to: CGPoint(x: hub.midX, y: hub.maxY))
                activeTrunk.addCurve(
                    to: CGPoint(x: laneX, y: hub.maxY + 16),
                    control1: CGPoint(x: hub.midX, y: hub.maxY + 10),
                    control2: CGPoint(x: laneX, y: hub.maxY + 6)
                )
                activeTrunk.addLine(to: CGPoint(x: laneX, y: chosenY))
                if accountKeys.isEmpty {
                    activeTrunk.addLine(to: CGPoint(x: accounts.minX, y: accounts.midY))
                }
                context.stroke(activeTrunk,
                    with: .color(chosenKey == nil ? palette.border : accent.opacity(0.85)),
                    style: chosenKey == nil ? idleStyle : activeStyle)

                for key in accountKeys {
                    guard let row = anchors[key] else { continue }
                    var stub = Path()
                    stub.move(to: CGPoint(x: laneX, y: row.midY))
                    stub.addLine(to: CGPoint(x: row.minX, y: row.midY))
                    if key == chosenKey {
                        context.stroke(stub, with: .color(accent.opacity(0.85)), style: activeStyle)
                    } else {
                        context.stroke(stub, with: .color(palette.border), style: idleStyle)
                    }
                }
            } else {
                // 先画未选中的静态灰线，再画选中的彩色虚线，避免遮挡
                for key in accountKeys where key != chosenKey {
                    guard let row = anchors[key] else { continue }
                    let start = CGPoint(x: hub.maxX, y: hub.midY)
                    let end = CGPoint(x: row.minX, y: row.midY)
                    var path = Path()
                    path.move(to: start)
                    path.addCurve(
                        to: end,
                        control1: CGPoint(x: start.x + 20, y: start.y),
                        control2: CGPoint(x: end.x - 20, y: end.y)
                    )
                    context.stroke(path, with: .color(palette.border), style: idleStyle)
                }

                let targetRow = chosenKey.flatMap { anchors[$0] } ?? accounts
                let start = CGPoint(x: hub.maxX, y: hub.midY)
                let end = CGPoint(x: targetRow.minX, y: targetRow.midY)
                var path = Path()
                path.move(to: start)
                path.addCurve(
                    to: end,
                    control1: CGPoint(x: start.x + 20, y: start.y),
                    control2: CGPoint(x: end.x - 20, y: end.y)
                )
                context.stroke(path,
                    with: .color(chosenKey == nil ? palette.border : accent.opacity(0.85)),
                    style: chosenKey == nil ? idleStyle : activeStyle)
            }
        }
    }
}

// MARK: - 飞舞的 magpie（沿虚线往返）

/// 在舞台虚线上飞行的小 magpie logo：出站从 Agent 飞向枢纽，再从枢纽飞向候选账号；
/// 返程从账号飞回枢纽。路径使用与虚线一致的控制点，鸟身随切线轻微倾斜。
struct RoutingStageFliers: View {
    let flights: [RoutingFlight]
    var palette: MagpieAnimationPalette = .standard
    var snapshotPhase: Double? = nil
    var birdScale: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func makeFlights(
        anchors: [String: CGRect],
        colors: [String: Color],
        accent: Color,
        chosenAccountIndex: Int?
    ) -> [RoutingFlight] {
        guard let hub = anchors["hub"] else { return [] }
        var out: [RoutingFlight] = []

        let agentKeys = anchors.keys
            .filter { $0.hasPrefix("agent-") }
            .sorted {
                (Int($0.dropFirst("agent-".count)) ?? 0) < (Int($1.dropFirst("agent-".count)) ?? 0)
            }
        for (index, key) in agentKeys.enumerated() {
            guard let agent = anchors[key] else { continue }
            let start = CGPoint(x: agent.maxX, y: agent.midY)
            let end = CGPoint(x: hub.minX, y: hub.midY)
            let cubic = RoutingCubic(
                p0: start,
                p1: CGPoint(x: start.x + (end.x - start.x) * 0.45, y: start.y),
                p2: CGPoint(x: start.x + (end.x - start.x) * 0.55, y: end.y),
                p3: end
            )
            out.append(
                RoutingFlight(
                    id: "agent-\(index)",
                    segments: [cubic],
                    color: colors[key] ?? accent,
                    duration: 1.55,
                    delay: Double(index) * 0.42,
                    cycle: 2.35,
                    reversed: false
                )
            )
        }

        if let chosenAccountIndex,
           let accounts = anchors["accounts"],
           let targetRect = anchors["account-\(chosenAccountIndex)"] {
            let rowEnd = CGPoint(x: targetRect.minX, y: targetRect.midY)
            let segments: [RoutingCubic]

            if accounts.minX < hub.midX {
                let start = CGPoint(x: hub.midX, y: hub.maxY)
                let laneX = accounts.minX - 14
                let curve = RoutingCubic(
                    p0: start,
                    p1: CGPoint(x: hub.midX, y: hub.maxY + 10),
                    p2: CGPoint(x: laneX, y: hub.maxY + 6),
                    p3: CGPoint(x: laneX, y: hub.maxY + 16)
                )
                segments = [
                    curve,
                    .line(from: curve.p3, to: CGPoint(x: laneX, y: rowEnd.y)),
                    .line(from: CGPoint(x: laneX, y: rowEnd.y), to: rowEnd)
                ]
            } else {
                let start = CGPoint(x: hub.maxX, y: hub.midY)
                segments = [
                    RoutingCubic(
                        p0: start,
                        p1: CGPoint(x: start.x + 20, y: start.y),
                        p2: CGPoint(x: rowEnd.x - 20, y: rowEnd.y),
                        p3: rowEnd
                    )
                ]
            }

            out.append(
                RoutingFlight(
                    id: "outbound",
                    segments: segments,
                    color: accent,
                    duration: 1.4,
                    delay: 0.4,
                    cycle: 2.3,
                    reversed: false
                )
            )
            out.append(
                RoutingFlight(
                    id: "inbound",
                    segments: segments,
                    color: accent,
                    duration: 1.4,
                    delay: 1.5,
                    cycle: 2.3,
                    reversed: true
                )
            )
        }

        return out
    }

    var body: some View {
        if let snapshotPhase {
            // ActivityKit 渲染状态快照，不依赖扩展内持续运行的 TimelineView。
            // 相位仍交给原版 RoutingFlight 求姿态；SwiftUI 在更新之间插值位置与转向。
            birds(now: 0, snapshot: MagpieRouteMath.unit(snapshotPhase))
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: snapshotPhase)
        } else {
            MagpieThermalTimeline { date in
                birds(now: date.timeIntervalSinceReferenceDate, snapshot: nil)
            }
        }
    }

    private func birds(now: TimeInterval, snapshot: Double?) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(flights) { flight in
                let time = snapshot.map { $0 * flight.duration - flight.delay } ?? now
                if let pose = flight.pose(at: time) {
                    flyingBird(flight: flight, pose: pose, now: snapshot ?? now)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func flyingBird(flight: RoutingFlight, pose: RoutingFlightPose, now: TimeInterval) -> some View {
        let bob = CGFloat(sin(now * 9 + flight.delay * 5) * 1.4)
        let pitch = atan2(pose.dy, max(abs(pose.dx), 0.001))
        let bank = max(min(pitch * 0.35, CGFloat.pi / 8), -CGFloat.pi / 8)
        let flapProg = (now + flight.delay).truncatingRemainder(dividingBy: 0.42) / 0.42
        let facingRight = pose.dx >= 0

        return OriginalFlyingMagpie(color: flight.color, progress: flapProg, isReturn: flight.reversed, palette: palette)
            .scaleEffect(birdScale)
            .scaleEffect(x: facingRight ? 1 : -1, y: 1)
            .rotationEffect(.radians(facingRight ? bank : -bank))
            .opacity(pose.opacity)
            .position(x: pose.point.x, y: pose.point.y + bob)
    }
}

struct RoutingFlight: Identifiable {
    let id: String
    let segments: [RoutingCubic]
    let color: Color
    let duration: TimeInterval
    let delay: TimeInterval
    let cycle: TimeInterval
    let reversed: Bool

    func pose(at now: TimeInterval) -> RoutingFlightPose? {
        guard now.isFinite, delay.isFinite, duration.isFinite, duration > 0,
              cycle.isFinite, cycle > 0, (now + delay).isFinite,
              !segments.isEmpty, segments.allSatisfy(\.isFinite) else { return nil }
        let local = ((now + delay).truncatingRemainder(dividingBy: cycle)) / duration
        guard local >= 0, local <= 1 else { return nil }
        let t = reversed ? 1 - local : local
        guard let current = point(at: t) else { return nil }
        let ahead = point(at: min(t + 0.012, 1)) ?? current
        let behind = point(at: max(t - 0.012, 0)) ?? current
        let dx = ahead.x - behind.x
        let dy = ahead.y - behind.y
        guard current.x.isFinite, current.y.isFinite, dx.isFinite, dy.isFinite else { return nil }
        let fade = min(min(CGFloat(local) / 0.08, (1 - CGFloat(local)) / 0.08), 1)
        return RoutingFlightPose(
            point: current,
            dx: dx,
            dy: dy,
            opacity: max(fade, 0)
        )
    }

    private func point(at t: CGFloat) -> CGPoint? {
        guard !segments.isEmpty else { return nil }
        let clamped = CGFloat(MagpieRouteMath.unit(Double(t)))
        if segments.count == 1 {
            return segments[0].point(at: clamped)
        }
        let lengths = segments.map { $0.estimatedLength }
        let total = lengths.reduce(0, +)
        guard total.isFinite else { return nil }
        guard total > 0.001 else {
            return segments.last?.point(at: 1)
        }
        var target = clamped * total
        for (index, segment) in segments.enumerated() {
            let len = lengths[index]
            if target <= len || index == segments.count - 1 {
                let local = len > 0.001 ? min(max(target / len, 0), 1) : 1
                return segment.point(at: local)
            }
            target -= len
        }
        return segments.last?.point(at: 1)
    }
}

struct RoutingFlightPose {
    let point: CGPoint
    let dx: CGFloat
    let dy: CGFloat
    let opacity: CGFloat
}

struct RoutingCubic {
    let p0: CGPoint
    let p1: CGPoint
    let p2: CGPoint
    let p3: CGPoint

    static func line(from: CGPoint, to: CGPoint) -> RoutingCubic {
        RoutingCubic(
            p0: from,
            p1: CGPoint(x: from.x + (to.x - from.x) / 3, y: from.y + (to.y - from.y) / 3),
            p2: CGPoint(x: from.x + (to.x - from.x) * 2 / 3, y: from.y + (to.y - from.y) * 2 / 3),
            p3: to
        )
    }

    var isFinite: Bool {
        [p0, p1, p2, p3].allSatisfy { $0.x.isFinite && $0.y.isFinite }
    }

    var estimatedLength: CGFloat {
        var total: CGFloat = 0
        var prev = p0
        let steps = 8
        for i in 1...steps {
            let pt = point(at: CGFloat(i) / CGFloat(steps))
            total += hypot(pt.x - prev.x, pt.y - prev.y)
            prev = pt
        }
        return total
    }

    func point(at t: CGFloat) -> CGPoint {
        let t = CGFloat(MagpieRouteMath.unit(Double(t)))
        let u = 1 - t
        let x = u * u * u * p0.x + 3 * u * u * t * p1.x + 3 * u * t * t * p2.x + t * t * t * p3.x
        let y = u * u * u * p0.y + 3 * u * u * t * p1.y + 3 * u * t * t * p2.y + t * t * t * p3.y
        return CGPoint(x: x, y: y)
    }
}

// MARK: - 原版 Web 路由飞鸟 (.rt-flier / routing.js / routing.css 1:1 对齐)

/// Web 原版 FLIER:
/// - 面向右侧，喙尖叼着当前请求的 packet 能量点（能量点中心与舞台虚线点 1:1 重合）
/// - 远侧翅膀与近侧翅膀自肩部按 rtflap 0.42s 周期真实扑动（scaleY: 1.0 -> -0.62，伴随 -8° 扇动倾角）
/// - 躯干、白色腹部、近侧翅膀白条纹与喙部 1:1 纯量级对齐 Web SVG
struct OriginalFlyingMagpie: View {
    let color: Color
    let progress: Double // 0...1 (0.42s 周期)
    var isReturn: Bool = false
    var palette: MagpieAnimationPalette = .standard

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)

            let p = CGFloat(MagpieRouteMath.unit(progress))
            let (nearScaleY, nearSkew) = Self.flapTransform(t: p)

            let farP = CGFloat((Double(p) + 0.0714).truncatingRemainder(dividingBy: 1.0))
            let (farScaleY, farSkew) = Self.flapTransform(t: farP)

            // 基础变换：内部 (x, y) 先平移 (-6.5, 3.2)，再放大 1.2 倍，并对齐到 center
            let baseTransform = CGAffineTransform(translationX: -6.5, y: 3.2)
                .concatenating(CGAffineTransform(scaleX: 1.2, y: 1.2))
                .concatenating(CGAffineTransform(translationX: center.x, y: center.y))
            let featherColor = palette.feather

            // 1. 远侧翅膀 (.wing.far, opacity 0.45)
            let farShoulder = CGPoint(x: -11.5, y: -3.3)
            let farWingTransform = wingTransform(shoulder: farShoulder, scaleY: farScaleY, skew: farSkew)
                .concatenating(baseTransform)
            var farWingPath = Path()
            farWingPath.move(to: CGPoint(x: -14.5, y: -3.4))
            farWingPath.addCurve(to: CGPoint(x: -8.6, y: -18.6), control1: CGPoint(x: -16.5, y: -9.5), control2: CGPoint(x: -14.2, y: -15.0))
            farWingPath.addCurve(to: CGPoint(x: -9.2, y: -3.2), control1: CGPoint(x: -9.4, y: -12.6), control2: CGPoint(x: -9.6, y: -7.4))
            farWingPath.closeSubpath()
            context.fill(farWingPath.applying(farWingTransform), with: .color(featherColor.opacity(0.45)))

            // 2. 尾巴 (.tail)
            var tailPath = Path()
            tailPath.move(to: CGPoint(x: -31.5, y: 3.1))
            tailPath.addLine(to: CGPoint(x: -18.6, y: -1.8))
            tailPath.addLine(to: CGPoint(x: -17.4, y: 1.2))
            tailPath.addLine(to: CGPoint(x: -30.8, y: 4.6))
            tailPath.closeSubpath()
            context.fill(tailPath.applying(baseTransform), with: .color(featherColor))

            // 3. 躯干 (.body)
            var bodyPath = Path()
            bodyPath.addEllipse(in: CGRect(x: -12.2 - 7.6, y: -1.4 - 3.9, width: 15.2, height: 7.8))
            bodyPath.addEllipse(in: CGRect(x: -4.9 - 3.1, y: -3.7 - 3.1, width: 6.2, height: 6.2))
            bodyPath.move(to: CGPoint(x: -2.3, y: -4.8))
            bodyPath.addLine(to: CGPoint(x: 1.4, y: -3.3))
            bodyPath.addLine(to: CGPoint(x: -2.3, y: -2.2))
            bodyPath.closeSubpath()
            context.fill(bodyPath.applying(baseTransform), with: .color(featherColor))

            // 4. 白色腹部 (.belly)
            var bellyPath = Path()
            bellyPath.addEllipse(in: CGRect(x: -12.8 - 4.3, y: 0.4 - 1.6, width: 8.6, height: 3.2))
            context.fill(bellyPath.applying(baseTransform), with: .color(palette.card))

            // 5. 近侧翅膀 (.wing.near)
            let nearShoulder = CGPoint(x: -12.0, y: -3.0)
            let nearWingTransform = wingTransform(shoulder: nearShoulder, scaleY: nearScaleY, skew: nearSkew)
                .concatenating(baseTransform)

            var nearWingPath = Path()
            nearWingPath.move(to: CGPoint(x: -15.6, y: -3.2))
            nearWingPath.addCurve(to: CGPoint(x: -8.4, y: -20.4), control1: CGPoint(x: -17.8, y: -10.2), control2: CGPoint(x: -15.2, y: -16.4))
            nearWingPath.addCurve(to: CGPoint(x: -8.8, y: -2.8), control1: CGPoint(x: -9.3, y: -13.6), control2: CGPoint(x: -9.4, y: -7.8))
            nearWingPath.closeSubpath()
            context.fill(nearWingPath.applying(nearWingTransform), with: .color(featherColor))

            var barPath = Path()
            barPath.move(to: CGPoint(x: -14.6, y: -5.6))
            barPath.addCurve(to: CGPoint(x: -10.4, y: -17.2), control1: CGPoint(x: -15.4, y: -10.4), control2: CGPoint(x: -13.8, y: -14.4))
            context.stroke(
                barPath.applying(nearWingTransform),
                with: .color(palette.card),
                style: StrokeStyle(lineWidth: 1.3 * 1.2, lineCap: .round)
            )

            // 6. 喙尖能量球 (.pkt) - 中心正好在 center (0, 0)
            let dotRect = CGRect(x: center.x - 4.5, y: center.y - 4.5, width: 9, height: 9)
            if isReturn {
                context.fill(Path(ellipseIn: dotRect), with: .color(palette.card))
                context.stroke(Path(ellipseIn: dotRect), with: .color(color), style: StrokeStyle(lineWidth: 2.25))
            } else {
                context.fill(Path(ellipseIn: dotRect), with: .color(color))
            }
        }
        .frame(width: 90, height: 44)
    }

    static func flapTransform(t: CGFloat) -> (scaleY: CGFloat, skew: CGFloat) {
        let t = CGFloat(MagpieRouteMath.unit(Double(t)))
        if t <= 0.55 {
            let u = t / 0.55
            let s = u * u * (3.0 - 2.0 * u)
            let scaleY = 1.0 - 1.62 * s
            let skew = (-8.0 * .pi / 180.0) * s
            return (scaleY, skew)
        } else {
            let u = (t - 0.55) / 0.45
            let s = u * u * (3.0 - 2.0 * u)
            let scaleY = -0.62 + 1.62 * s
            let skew = (-8.0 * .pi / 180.0) * (1.0 - s)
            return (scaleY, skew)
        }
    }

    private func wingTransform(shoulder: CGPoint, scaleY: CGFloat, skew: CGFloat) -> CGAffineTransform {
        CGAffineTransform(translationX: -shoulder.x, y: -shoulder.y)
            .concatenating(CGAffineTransform(a: 1.0, b: 0.0, c: tan(skew), d: scaleY, tx: 0.0, ty: 0.0))
            .concatenating(CGAffineTransform(translationX: shoulder.x, y: shoulder.y))
    }
}
