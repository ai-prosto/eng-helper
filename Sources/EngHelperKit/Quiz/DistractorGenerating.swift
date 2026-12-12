import Foundation

/// Produces plausible-but-wrong glosses for a word, used as quiz
/// distractors when the vocabulary itself is too small to supply
/// enough (roadmap item 7). The App target implements this over the
/// `claude` CLI; an implementation over the Claude API with a stored
/// key is a planned alternative (see README roadmap).
public protocol DistractorGenerating: Sendable {
    /// Up to `DistractorPrompt.count` wrong glosses for the word, or
    /// a throw when generation failed. An empty array is a failure
    /// too — the caller treats only a non-empty result as done.
    func distractors(word: String, gloss: String) async throws -> [String]
}

/// The one prompt every generator implementation sends, so the model
/// swap (CLI today, API later) changes transport only.
public enum DistractorPrompt {
    /// Distractors requested per word: enough for one question
    /// (`QuizEngine.optionCount` - 1).
    public static let count = 3

    public static func build(word: String, gloss: String) -> String {
        """
        You help build an English vocabulary quiz. The quiz shows a \
        word and four short glosses; the learner picks the right one.

        Word: "\(word)"
        Its correct gloss: "\(gloss)"

        Write \(count) plausible but incorrect glosses for this word: \
        the same style and length as the correct gloss, each clearly \
        wrong for this word, each describing a different believable \
        meaning. Do not reuse the correct gloss or trivial variations \
        of it.

        Reply with only a JSON array of \(count) strings and nothing \
        else.
        """
    }
}

/// Parses a generator's reply. Tolerant of the one deviation models
/// actually produce — a fenced code block around the JSON — and strict
/// about everything else.
public enum DistractorResponse {
    /// The distractors from `text`: trimmed, deduplicated ignoring
    /// case, never equal to the word's own gloss, capped at
    /// `DistractorPrompt.count`. Empty when the reply is not a JSON
    /// array of strings or nothing usable remains.
    public static func parse(_ text: String, gloss: String) -> [String] {
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("```") {
            body = body
                .split(separator: "\n", omittingEmptySubsequences: false)
                .dropFirst()
                .dropLast()
                .joined(separator: "\n")
        }
        guard let data = body.data(using: .utf8),
              let items = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }

        var seen: Set<String> = [gloss.vocabularyKey]
        var result: [String] = []
        for item in items {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  seen.insert(trimmed.vocabularyKey).inserted else { continue }
            result.append(trimmed)
            if result.count == DistractorPrompt.count { break }
        }
        return result
    }
}
