import ActivityKit
import Foundation

struct MagpieRouteTaskAttributes: ActivityAttributes {
    enum Phase: String, Codable, Hashable {
        case running, failover, completed, failed
        var isTerminal: Bool { self == .completed || self == .failed }
    }

    struct ContentState: Codable, Hashable {
        var agentName: String
        var modelName: String
        var strategyLabel: String
        var chosenAccount: String
        var backupAccount: String?
        var accentHex: String?
        var providerColor: String?
        var isRoutingActive: Bool
        var flightPhase: Double
        var taskTitle: String
        var stepDetail: String
        var completedSteps: Int
        var totalSteps: Int
        var startedAt: Date
        var phase: Phase
        var endedAt: Date? = nil
        var hasChosenAccount: Bool = false

        var progressTotal: Int { max(totalSteps, 0) }
        var progressCompleted: Int { min(max(completedSteps, 0), progressTotal) }
        var progress: Double {
            guard progressTotal > 0 else { return 0 }
            return Double(progressCompleted) / Double(progressTotal)
        }
        var safeFlightPhase: Double { MagpieRouteMath.unit(flightPhase) }
        var stepsLabel: String { "\(progressCompleted)/\(progressTotal)" }

        func elapsed(at now: Date) -> TimeInterval {
            let value = (endedAt ?? now).timeIntervalSince(startedAt)
            return value.isFinite ? max(0, value) : 0
        }
    }

    let routeID: Int64
    let sourceID: UUID
}

/// Identifiers stay in the app. Only a digest of the host/environment/thread/run tuple is shared.
struct MagpieSessionTaskAttributes: ActivityAttributes {
    enum Phase: String, Codable, Hashable {
        case running, waiting, completed, failed, cancelled
        var isTerminal: Bool { self == .completed || self == .failed || self == .cancelled }
    }
    struct ContentState: Codable, Hashable {
        let title, detail, model: String
        let startedAt: Date
        let endedAt: Date?
        let completed, total: Int
        let phase: Phase
        var syncLost: Bool? = nil
    }
    let runKey: String
}
