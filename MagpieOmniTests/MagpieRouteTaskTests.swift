import XCTest
import SwiftUI
import UIKit
@testable import MagpieOmni

@MainActor final class MagpieRouteTaskTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func route(_ fields: String = "") throws -> GatewayRouteDTO {
        let suffix = fields.isEmpty ? "" : "," + fields
        return try JSONDecoder().decode(GatewayRouteDTO.self, from: Data("{\"id\":42\(suffix)}".utf8))
    }

    private func state() throws -> MagpieRouteTaskAttributes.ContentState {
        MagpieRouteProjection.state(for: try route(), masked: false, now: now)
    }

    func testTaskSnapshotDoesNotInventProgressOrExposeMaskedTitle() throws {
        func task(total: Int, done: Int, run: String = "a") -> MagpieTaskUpdate {
            MagpieTaskUpdate(hostId: "test", environmentId: "env", threadId: "item", runId: run,
                             generation: 2, title: "布局检查", model: "Demo", detail: "正在测试",
                             startedAtMs: now.timeIntervalSince1970 * 1000, completed: done, total: total, phase: .running)
        }
        let unknown = task(total: 0, done: 0)
        let hidden = try XCTUnwrap(unknown.state(masked: true, now: now))
        XCTAssertEqual(hidden.total, 0)
        XCTAssertTrue(hidden.model.isEmpty)
        XCTAssertNotEqual(hidden.title, unknown.title)
        XCTAssertNil(hidden.endedAt)
        let actual = try XCTUnwrap(task(total: 5, done: 2).state(masked: false, now: now))
        XCTAssertEqual(actual.title, unknown.title)
        XCTAssertEqual(actual.completed, 2)
        XCTAssertEqual(actual.total, 5)
        XCTAssertEqual(unknown.runKey, task(total: 5, done: 2).runKey)
        XCTAssertNotEqual(unknown.runKey, task(total: 5, done: 2, run: "b").runKey)
        XCTAssertNil(task(total: 1, done: 2).state(masked: false, now: now))
        XCTAssertNil(task(total: 1, done: -1).state(masked: false, now: now))
        XCTAssertLessThan(try JSONEncoder().encode(actual).count, 4096)
    }

    func testSessionCancellationUsesServerEndAndKeepsLastRealProgress() throws {
        let start = now.addingTimeInterval(-100)
        let finish = now.addingTimeInterval(-20)
        let update = MagpieTaskUpdate(hostId: "test", environmentId: "env", threadId: "item", runId: "one",
                                     generation: 3, title: "布局检查", model: "Demo", detail: "已取消",
                                     startedAtMs: start.timeIntervalSince1970 * 1000, completed: 1, total: 5,
                                     phase: .cancelled, endedAtMs: finish.timeIntervalSince1970 * 1000)
        let state = try XCTUnwrap(update.state(masked: false, now: now))
        XCTAssertTrue(state.phase.isTerminal)
        XCTAssertEqual(state.endedAt, finish)
        XCTAssertEqual(state.startedAt, start)
        XCTAssertEqual(state.completed, 1)
        XCTAssertEqual(state.total, 5)
        let other = MagpieTaskUpdate(hostId: "another", environmentId: "env", threadId: "item", runId: "one",
                                    generation: 3, title: "布局检查", model: "Demo", detail: "等待同步",
                                    startedAtMs: start.timeIntervalSince1970 * 1000, completed: 1, total: 5,
                                    phase: .running, syncLost: true)
        XCTAssertNotEqual(update.runKey, other.runKey)
        let offline = try XCTUnwrap(other.state(masked: true, now: now))
        XCTAssertEqual(offline.syncLost, true)
        XCTAssertEqual(offline.completed, 1)
        XCTAssertNil(offline.endedAt)
        XCTAssertTrue(offline.model.isEmpty)
    }

    func testProjectionUsesActualRetryAndBackupInsteadOfPlannedProvider() throws {
        let row = try route(#""agent":"codex","model":"gpt-6.1-sol","provider":"planned","sessionTitle":"测试任务","group":{"id":"g","routing":"rotate"},"tries":[{"id":"planned","status":503},{"id":"winner"}],"order":[{"id":"planned","name":"备选"},{"id":"winner","name":"命中"}]"#)
        let value = MagpieRouteProjection.state(for: row, masked: false, now: now)
        XCTAssertEqual(value.agentName, "codex")
        XCTAssertEqual(value.modelName, "gpt-6.1-sol")
        XCTAssertEqual(value.strategyLabel, RoutingStagePalette.strategyShort("rotate"))
        XCTAssertEqual(value.phase, .failover)
        XCTAssertEqual(value.chosenAccount, "命中")
        XCTAssertEqual(value.backupAccount, "备选")
        XCTAssertEqual(value.completedSteps, 1)
        XCTAssertEqual(value.totalSteps, 3)
        XCTAssertEqual(value.accentHex, MagpieRouteBrand.hex(for: "codex"))
        XCTAssertTrue(value.isRoutingActive)
        XCTAssertTrue(value.hasChosenAccount)
        XCTAssertEqual(value.startedAt, now)
    }

    func testUnknownExecutionDoesNotClaimFirstCandidateWasChosen() throws {
        let row = try route(#""provider":"planned","tries":[{"status":503}],"order":[{"id":"planned","name":"候选"}]"#)
        let value = MagpieRouteProjection.state(for: row, masked: false, now: now)
        XCTAssertNotEqual(value.chosenAccount, "候选")
        XCTAssertFalse(value.hasChosenAccount)
        XCTAssertEqual(value.completedSteps, 0)
        XCTAssertEqual(value.phase, .running)
    }

    func testRunningResponseCompletionFailureAndCancellationProjection() throws {
        let responding = try route(#""provider":"account","ttft":20,"out":4"#)
        let running = MagpieRouteProjection.state(for: responding, masked: false, now: now)
        XCTAssertEqual(running.completedSteps, 2)
        XCTAssertEqual(running.phase, .running)
        let recovered = try route(#""provider":"account","out":8,"tries":[{"id":"old","status":503},{"id":"account"}]"#)
        XCTAssertEqual(MagpieRouteProjection.state(for: recovered, masked: false, now: now).phase, .running)
        let completed = MagpieRouteProjection.state(for: try route(#""done":true,"status":200"#), masked: false, now: now)
        XCTAssertEqual(completed.progress, 1)
        XCTAssertEqual(completed.phase, .completed)
        XCTAssertFalse(completed.isRoutingActive)
        XCTAssertEqual(completed.endedAt, now)
        for fields in [#""done":true,"status":503"#, #""done":true,"error":"upstream error""#, #""done":true,"canceled":true"#] {
            let failed = MagpieRouteProjection.state(for: try route(fields), masked: false, now: now)
            XCTAssertEqual(failed.phase, .failed)
            XCTAssertLessThan(failed.progress, 1)
            XCTAssertFalse(failed.isRoutingActive)
        }
    }

    func testMaskingCoversAccountsAndTaskTitle() throws {
        let row = try route(#""sessionTitle":"private title","provider":"winner","order":[{"id":"winner","name":"private account"},{"id":"backup","name":"private backup"}]"#)
        let value = MagpieRouteProjection.state(for: row, masked: true, now: now)
        let encoded = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        for raw in ["private title", "private account", "private backup", "winner", "backup"] {
            // 只检查用户数据值；backupAccount 本身是固定字段名。
            XCTAssertFalse(encoded.contains("\"\(raw)\""))
        }
        XCTAssertNotNil(value.backupAccount)
    }

    func testTimerOriginAndTerminalElapsedTimeStayStable() throws {
        let first = try state()
        let next = MagpieRouteProjection.state(for: try route(#""provider":"account""#), masked: false, previous: first, now: now.addingTimeInterval(20))
        XCTAssertEqual(first.startedAt, next.startedAt)
        XCTAssertEqual(next.elapsed(at: now.addingTimeInterval(20)), 20)
        let end = MagpieRouteProjection.state(for: try route(#""done":true,"status":200"#), masked: false, previous: next, now: now.addingTimeInterval(30))
        XCTAssertEqual(end.elapsed(at: now.addingTimeInterval(300)), 30)
        var future = first
        future.startedAt = now.addingTimeInterval(60)
        XCTAssertEqual(future.elapsed(at: now), 0)
        future.startedAt = Date(timeIntervalSinceReferenceDate: -.infinity)
        XCTAssertEqual(future.elapsed(at: now), 0)
    }

    func testProgressClampsNegativeUnknownAndOverflowSizedCounts() throws {
        for (completed, total, expected) in [(5, 0, 0.0), (-1, 3, 0.0), (99, 3, 1.0), (3, -1, 0.0), (Int.max, Int.max, 1.0), (Int.min, Int.max, 0.0)] {
            var value = try state()
            value.completedSteps = completed
            value.totalSteps = total
            XCTAssertEqual(value.progress, expected)
            XCTAssertTrue(value.progress.isFinite)
            XCTAssertGreaterThanOrEqual(value.progressCompleted, 0)
            XCTAssertLessThanOrEqual(value.progressCompleted, value.progressTotal)
        }
    }

    func testPhaseClampsAndActivityKitStateRoundTripsWithinPayloadLimit() throws {
        var value = try state()
        for phase in [Double.nan, .infinity, -.infinity, -1, 2] {
            value.flightPhase = phase
            XCTAssertTrue(value.safeFlightPhase.isFinite)
            XCTAssertTrue((0...1).contains(value.safeFlightPhase))
        }
        value.flightPhase = 0.48
        value.taskTitle = String(repeating: "任务", count: 96)
        let data = try JSONEncoder().encode(value)
        XCTAssertLessThan(data.count, 4096)
        XCTAssertEqual(try JSONDecoder().decode(MagpieRouteTaskAttributes.ContentState.self, from: data), value)
    }

    func testSharedPaletteMatchesAppAndHasContrastInBothAppearances() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let shared = MagpieAnimationPalette.standard
            let app = MagpieAnimationPalette.magpieTheme
            XCTAssertEqual(UIColor(shared.card).resolvedColor(with: traits), UIColor(app.card).resolvedColor(with: traits))
            XCTAssertEqual(UIColor(shared.feather).resolvedColor(with: traits), UIColor(app.feather).resolvedColor(with: traits))
            var fr: CGFloat = 0, fg: CGFloat = 0, fb: CGFloat = 0, fa: CGFloat = 0
            var cr: CGFloat = 0, cg: CGFloat = 0, cb: CGFloat = 0, ca: CGFloat = 0
            XCTAssertTrue(UIColor(shared.feather).resolvedColor(with: traits).getRed(&fr, green: &fg, blue: &fb, alpha: &fa))
            XCTAssertTrue(UIColor(shared.card).resolvedColor(with: traits).getRed(&cr, green: &cg, blue: &cb, alpha: &ca))
            XCTAssertGreaterThan(abs((fr + fg + fb) / 3 - (cr + cg + cb) / 3), 0.5)
        }
    }
}

@MainActor final class MagpieOriginalRoutingMathTests: XCTestCase {
    private func flight(segments: [RoutingCubic]? = nil, duration: Double = 1, cycle: Double = 2, delay: Double = 0, reversed: Bool = false) -> RoutingFlight {
        RoutingFlight(id: "test", segments: segments ?? [.line(from: .zero, to: CGPoint(x: 100, y: 40))],
                      color: .blue, duration: duration, delay: delay, cycle: cycle, reversed: reversed)
    }

    func testOriginalCubicAndFlightSamplePositions() throws {
        let cubic = RoutingCubic.line(from: .zero, to: CGPoint(x: 100, y: 40))
        XCTAssertEqual(cubic.point(at: 0), .zero)
        XCTAssertEqual(cubic.point(at: 1), CGPoint(x: 100, y: 40))
        let middle = try XCTUnwrap(flight().pose(at: 0.5))
        XCTAssertEqual(middle.point.x, 50, accuracy: 0.0001)
        XCTAssertEqual(middle.point.y, 20, accuracy: 0.0001)
        XCTAssertEqual(middle.opacity, 1)
        let reverse = try XCTUnwrap(flight(reversed: true).pose(at: 0.25))
        XCTAssertEqual(reverse.point.x, 75, accuracy: 0.0001)
        XCTAssertNil(flight().pose(at: 1.5))
    }

    func testInvalidTimingsAndCoordinatesCannotProduceNaNPose() {
        for value in [Double.nan, .infinity, -.infinity] {
            XCTAssertNil(flight().pose(at: value))
            XCTAssertNil(flight(duration: value).pose(at: 0.5))
            XCTAssertNil(flight(cycle: value).pose(at: 0.5))
            XCTAssertNil(flight(delay: value).pose(at: 0.5))
        }
        XCTAssertNil(flight(duration: 0).pose(at: 0))
        XCTAssertNil(flight(cycle: 0).pose(at: 0))
        XCTAssertNil(flight(duration: -1).pose(at: 0))
        XCTAssertNil(flight(segments: []).pose(at: 0.5))
        let broken = RoutingCubic(p0: CGPoint(x: CGFloat.nan, y: 0), p1: .zero, p2: .zero, p3: .zero)
        XCTAssertNil(flight(segments: [broken]).pose(at: 0.5))
    }

    func testDegenerateMultiSegmentFlightAndLargeClockStayFinite() throws {
        let point = CGPoint(x: 3, y: 8)
        let line = RoutingCubic.line(from: point, to: point)
        for time in [0.0, 0.5, 1.0, 1_000_000_000_000.5] {
            let pose = try XCTUnwrap(flight(segments: [line, line]).pose(at: time))
            XCTAssertEqual(pose.point, point)
            XCTAssertTrue(pose.dx.isFinite && pose.dy.isFinite && pose.opacity.isFinite)
        }
        let segments: [RoutingCubic] = [.line(from: .zero, to: point), line, .line(from: point, to: CGPoint(x: 50, y: 30))]
        for step in 0...100 {
            let pose = try XCTUnwrap(flight(segments: segments).pose(at: Double(step) / 100))
            XCTAssertTrue(pose.point.x.isFinite && pose.point.y.isFinite)
        }
    }

    func testOriginalWingKeyframesAndInvalidProgress() {
        XCTAssertEqual(OriginalFlyingMagpie.flapTransform(t: 0).scaleY, 1, accuracy: 0.000001)
        XCTAssertEqual(OriginalFlyingMagpie.flapTransform(t: 0.55).scaleY, -0.62, accuracy: 0.000001)
        XCTAssertEqual(OriginalFlyingMagpie.flapTransform(t: 1).scaleY, 1, accuracy: 0.000001)
        for progress in [CGFloat.nan, .infinity, -.infinity, -0.5, 2] + (0...100).map({ CGFloat($0) / 100 }) {
            let pose = OriginalFlyingMagpie.flapTransform(t: progress)
            XCTAssertTrue(pose.scaleY.isFinite && pose.skew.isFinite)
            XCTAssertGreaterThanOrEqual(pose.scaleY, -0.620001)
            XCTAssertLessThanOrEqual(pose.scaleY, 1.000001)
        }
    }

    func testSharedFlightFactoryKeepsOriginalOutboundAndReturnLegs() {
        let anchors: [String: CGRect] = [
            "agent-0": CGRect(x: 0, y: 20, width: 60, height: 30),
            "hub": CGRect(x: 120, y: 20, width: 40, height: 40),
            "accounts": CGRect(x: 230, y: 0, width: 90, height: 80),
            "account-0": CGRect(x: 230, y: 0, width: 90, height: 30)
        ]
        let flights = RoutingStageFliers.makeFlights(anchors: anchors, colors: ["agent-0": .blue], accent: .purple, chosenAccountIndex: 0)
        XCTAssertEqual(flights.map(\.id), ["agent-0", "outbound", "inbound"])
        XCTAssertEqual(flights.map(\.reversed), [false, false, true])
        XCTAssertEqual(flights.map(\.duration), [1.55, 1.4, 1.4])
        for value in flights {
            XCTAssertNotNil(value.pose(at: 0.5 * value.duration - value.delay))
        }
        XCTAssertTrue(RoutingStageFliers.makeFlights(anchors: [:], colors: [:], accent: .blue, chosenAccountIndex: nil).isEmpty)
    }
}
