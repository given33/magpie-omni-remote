import T3MobileCore

/// A cursor is valid only for a successfully applied snapshot in the same subscription scope.
struct T3SubscriptionCursor {
    private(set) var sequence: Int64?

    mutating func install(_ field: T3Value) {
        if case .integer(let value) = field, value >= 0 { sequence = value }
        else { sequence = nil }
    }

    mutating func applied(_ field: T3Value) {
        guard let previous = sequence else { return }
        if case .integer(let value) = field, value >= previous { sequence = value }
        else { sequence = nil }
    }

    func configure(_ fields: inout [String: T3Value]) {
        guard let sequence else { return }
        fields["afterSequence"] = .integer(sequence)
        fields["requestCompletionMarker"] = .bool(true)
    }
}
