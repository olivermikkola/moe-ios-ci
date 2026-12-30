import Foundation

/// Everything said since dictation started.
///
/// Apple's recognizer starts a new transcript after a pause of a second or two,
/// usually without marking the old one as final, so each result can hold only the
/// latest sentences. This keeps the finished part and adds the new one after it.
/// Where it can't tell a new sentence from a correction it keeps both: a repeated
/// word is easier to fix than a lost one.
public struct DictationTranscript: Equatable {
    /// Without a new word for this long, the recognizer may have started over.
    static let pause: TimeInterval = 1

    private var finished = ""
    private var current = ""
    private var currentEnded = false
    private var changedAt: TimeInterval = 0

    public init() {}

    public var text: String {
        [finished, current].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// - Parameters:
    ///   - ended: the recognizer says this utterance is complete.
    ///   - time: seconds on any clock that only moves forward.
    public mutating func update(_ result: String, ended: Bool, at time: TimeInterval) {
        let result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        if !result.isEmpty, result != current {
            if startsOver(result, at: time) { finishCurrent() }
            current = result
            changedAt = time
            currentEnded = false
        }
        if ended { currentEnded = true }
    }

    /// The next result comes from a new recognition task, which knows nothing of
    /// what was said before.
    public mutating func finishCurrent() {
        finished = text
        current = ""
        currentEnded = false
    }

    private func startsOver(_ result: String, at time: TimeInterval) -> Bool {
        let old = Self.words(current)
        let new = Self.words(result)
        guard !old.isEmpty, !new.isEmpty else { return false }
        let shared = zip(old, new).prefix { $0 == $1 }.count
        let muchShorter = new.count * 2 <= old.count
        let different = shared * 2 < min(old.count, new.count)
        if currentEnded { return new.count < old.count || different }
        if time - changedAt >= Self.pause { return muchShorter || different }
        // Mid-sentence corrections change a word or two, not the whole text.
        return old.count - new.count >= 3 && (muchShorter || different)
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map { $0.filter { $0.isLetter || $0.isNumber } }
            .filter { !$0.isEmpty }
    }
}
