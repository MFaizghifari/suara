import Foundation

/// Transcript hygiene: repetition-loop
/// collapse, replacement dictionary, punctuation-only filter, and the
/// markdown stripper for screen answers.
enum TextCleanup {
    static func finish(_ text: String, config: Config) -> String {
        var out = collapseRepetitions(text)
        for (wrong, right) in config.stringMap("replacements") {
            out = replaceCaseInsensitive(out, wrong, right)
        }
        // quiet-room clips can decode to bare punctuation — drop them
        guard out.rangeOfCharacter(from: .alphanumerics) != nil else { return "" }
        return out
    }

    static func collapseRepetitions(_ text: String, maxRepeats: Int = 3) -> String {
        var out = text
        for n in [3, 2, 1] {
            let pattern = "\\b((?:\\S+\\s+){\(n - 1)}\\S+)(?:\\s+\\1){\(maxRepeats),}"
            out = regexReplace(out, pattern, "$1", options: [.caseInsensitive])
        }
        return out
    }

    static func stripMarkdown(_ text: String) -> String {
        var out = text
        out = regexReplace(out, "```[a-zA-Z]*\\n?", "")
        out = out.replacingOccurrences(of: "```", with: "")
        out = regexReplace(out, "(?m)^\\s{0,3}#{1,6}\\s*", "")
        out = regexReplace(out, "(?m)^(\\s*)[*+]\\s+", "$1- ")
        out = regexReplace(out, "\\*\\*([^*]+)\\*\\*", "$1")
        out = regexReplace(out, "\\*([^*\\n]+)\\*", "$1")
        out = regexReplace(out, "__([^_]+)__", "$1")
        out = regexReplace(out, "(?<!\\w)_([^_\\n]+)_(?!\\w)", "$1")
        out = regexReplace(out, "`([^`]+)`", "$1")
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Instruction part if text starts with a screen trigger word, else nil.
    static func screenInstruction(_ text: String, triggers: [String]) -> String? {
        let alternatives = triggers.map { NSRegularExpression.escapedPattern(for: $0) }
            .joined(separator: "|")
        let pattern = "^\\W*(\(alternatives))\\b[\\s,.:;!-]*(.*)$"
        guard
            let regex = try? NSRegularExpression(
                pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators])
        else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
            let instructionRange = Range(match.range(at: 2), in: text)
        else { return nil }
        let instruction = String(text[instructionRange]).trimmingCharacters(
            in: .whitespacesAndNewlines)
        return instruction.isEmpty
            ? "Describe the important content of this screen briefly." : instruction
    }

    static func normalizedInstruction(_ text: String) -> String {
        return text.lowercased().unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0)
        }.map(String.init).joined()
    }

    private static func regexReplace(
        _ text: String, _ pattern: String, _ template: String,
        options: NSRegularExpression.Options = []
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return text
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(
            in: text, range: range, withTemplate: template)
    }

    private static func replaceCaseInsensitive(
        _ text: String, _ target: String, _ replacement: String
    ) -> String {
        let pattern = NSRegularExpression.escapedPattern(for: target)
        guard
            let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(
            in: text, range: range,
            withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
    }
}
