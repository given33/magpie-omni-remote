import Foundation

/// A bounded line console. Keeps cursor state across mux frames and discards
/// unsupported control sequences, including OSC titles and clipboard commands.
struct TerminalTextBuffer {
    private var lines: [[Character]] = [[]]
    private var col = 0
    private var row = 0
    private enum Mode { case text, escape, csi, osc, oscEscape }
    private var mode = Mode.text
    private var parameters = ""
    var text: String { lines.map { String($0) }.joined(separator: "\n") }
    mutating func append(_ chunk: String) {
        for c in chunk.unicodeScalars {
            switch mode {
            case .osc: if c.value == 7 { mode = .text } else if c.value == 27 { mode = .oscEscape }
            case .oscEscape: mode = c == "\\" ? .text : .osc
            case .escape:
                mode = c == "[" ? .csi : c == "]" ? .osc : .text; parameters = ""
            case .csi:
                if (64...126).contains(c.value) { apply(c); mode = .text }
                else if parameters.count < 40 { parameters.unicodeScalars.append(c) }
            case .text:
                switch c.value {
                case 27: mode = .escape
                case 13: col = 0
                case 10:
                    row += 1; col = 0
                    if row == lines.count { lines.append([]) }
                    if lines.count > 500 { lines.removeFirst(); row -= 1 }
                case 8: col = max(0, col - 1)
                case 9: col = min(2048, (col / 8 + 1) * 8)
                case 32...0x10ffff where c.value != 127:
                    guard col < 2048 else { continue }
                    if lines[row].count <= col { lines[row] += Array(repeating: " ", count: col + 1 - lines[row].count) }
                    lines[row][col] = Character(String(c)); col += 1
                default: break
                }
            }
        }
    }
    private mutating func apply(_ command: Unicode.Scalar) {
        let args = parameters.split(separator: ";", omittingEmptySubsequences: false).map { min(2048, max(0, Int($0) ?? 0)) }
        let n = max(1, args.first ?? 1)
        switch command {
        case "A": row = max(0, row - n)
        case "B": row = min(lines.count - 1, row + n)
        case "C": col = min(2048, col + n)
        case "D": col = max(0, col - n)
        case "G": col = n - 1
        case "H", "f": row = min(lines.count - 1, n - 1); col = max(0, (args.dropFirst().first ?? 1) - 1)
        case "K": if args.first == 2 { lines[row] = [] } else { lines[row] = Array(lines[row].prefix(col)) }
        case "J" where args.first == 2 || args.first == 3: lines = [[]]; row = 0; col = 0
        default: break
        }
    }
}
