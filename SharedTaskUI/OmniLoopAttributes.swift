import ActivityKit
import Foundation

enum OmniLoopLink: Hashable, Identifiable {
    case workflow(String), pr(String)
    var id: Self { self }
    var url: URL? {
        let kind: String, key: String
        switch self {
        case .workflow(let value): kind = "workflow"; key = value
        case .pr(let value): kind = "pr"; key = value
        }
        var parts = URLComponents()
        parts.scheme = "magpieomni"; parts.host = "loop"
        guard let encoded = key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        parts.percentEncodedPath = "/\(kind)/\(encoded)"
        return parts.url
    }
    init?(url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "magpieomni", parts.host == "loop", parts.user == nil,
              parts.password == nil, parts.port == nil, parts.query == nil, parts.fragment == nil else { return nil }
        let path = parts.percentEncodedPath.components(separatedBy: "/")
        guard path.count == 3, path[0].isEmpty, let key = path[2].removingPercentEncoding,
              !key.isEmpty, key.count <= 200, !key.contains(".."),
              key.range(of: #"[^A-Za-z0-9_./#-]"#, options: .regularExpression) == nil else { return nil }
        switch path[1] {
        case "workflow" where !key.contains("/") && !key.contains("#"): self = .workflow(key)
        case "pr": self = .pr(key)
        default: return nil
        }
    }
}

struct OmniLoopAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let completedSteps, totalSteps: Int
        let activeTier, activeModel, phase, detail: String
        let terminal: Bool
        let updatedAt: Int64
    }
    let workflowId, title, nodeLabel: String
    var link: URL? { OmniLoopLink.workflow(workflowId).url }
}
