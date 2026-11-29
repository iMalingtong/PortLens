import Foundation

/// Masks common credential values in command lines. Copy paths use the
/// redacted text; full command history is never stored.
enum CommandRedactor {
    static let mask = "••••••"

    private static let flagPattern = try! NSRegularExpression(
        pattern: "(--?(?:password|passwd|pwd|token|secret|api[-_]?key|access[-_]?key|secret[-_]?key|authorization|auth[-_]?token))(=|\\s+)([^\\s]+)",
        options: [.caseInsensitive]
    )
    private static let keyValuePattern = try! NSRegularExpression(
        pattern: "((?:password|passwd|token|secret|api[-_]?key|access[-_]?key|secret[-_]?key|authorization)=)([^&\\s]+)",
        options: [.caseInsensitive]
    )

    static func redact(_ command: String) -> String {
        var result = command
        for regex in [flagPattern, keyValuePattern] {
            let range = NSRange(result.startIndex..., in: result)
            let matches = regex.matches(in: result, range: range)
            for match in matches.reversed() {
                // The credential value is always the last capture group.
                guard match.numberOfRanges >= 3,
                      let valueRange = Range(match.range(at: match.numberOfRanges - 1), in: result) else { continue }
                result.replaceSubrange(valueRange, with: mask)
            }
        }
        return result
    }
}