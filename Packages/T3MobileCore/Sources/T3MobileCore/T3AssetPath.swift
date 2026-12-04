import Foundation

/// Only signed, same-origin asset routes may carry a paired-device credential.
public enum T3AssetPath {
    public static func accepts(_ path: String, upload: Bool) -> Bool {
        guard path.utf8.count <= 4096, !path.contains("\\"),
              !path.contains("?"), !path.contains("#"), !path.contains(".."),
              !path.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }) else { return false }
        let lower = path.lowercased()
        guard lower.range(of: #"%(?:0[0-9a-f]|1[0-9a-f]|7f|2f|5c|25|2e)"#, options: .regularExpression) == nil else { return false }
        let pattern = upload ? #"^/api/attachments/upload/[A-Za-z0-9_.-]+$"# : #"^/api/assets/[A-Za-z0-9_.-]+/[^/\\?#\s]+$"#
        return path.range(of: pattern, options: .regularExpression) != nil
    }
}
