import XCTest
@testable import MoEKit

final class DictationTranscriptTests: XCTestCase {
    /// Says each sentence word by word, the way partial results arrive, with the
    /// recognizer starting over after every pause.
    private func dictate(_ sentences: [String], pause: TimeInterval, marksEnd: Bool) -> String {
        var transcript = DictationTranscript()
        var time: TimeInterval = 100
        for sentence in sentences {
            time += pause
            let words = sentence.split(separator: " ")
            for count in 1...words.count {
                transcript.update(words.prefix(count).joined(separator: " "), ended: false, at: time)
                time += 0.3
            }
            if marksEnd { transcript.update(sentence, ended: true, at: time) }
        }
        return transcript.text
    }

    func testFiftySentencesWithPausesAreAllKept() {
        let openings = ["I think we should", "I think", "So", "The next thing is", "Yes"]
        let sentences = (1...50).map { "\(openings[$0 % openings.count]) point number \($0)" }
        let whole = sentences.joined(separator: " ")
        XCTAssertEqual(dictate(sentences, pause: 2, marksEnd: false), whole)
        XCTAssertEqual(dictate(sentences, pause: 2, marksEnd: true), whole)
        XCTAssertEqual(dictate(sentences, pause: 0.2, marksEnd: true), whole)
    }

    func testVeryShortSentencesAreKept() {
        let sentences = ["Hello", "There", "I think", "I do", "Okay"]
        XCTAssertEqual(dictate(sentences, pause: 1.5, marksEnd: false), "Hello There I think I do Okay")
    }

    func testATranscriptThatKeepsGrowingIsNotRepeated() {
        var transcript = DictationTranscript()
        transcript.update("Fix the bug", ended: true, at: 1)
        transcript.update("Fix the bug.", ended: true, at: 3)
        transcript.update("Fix the bug. Then ship it", ended: false, at: 6)
        XCTAssertEqual(transcript.text, "Fix the bug. Then ship it")
    }

    func testCorrectionsReplaceWords() {
        var transcript = DictationTranscript()
        transcript.update("Right", ended: false, at: 1)
        transcript.update("Write a", ended: false, at: 1.3)
        transcript.update("Write a test for the male", ended: false, at: 1.6)
        transcript.update("Write a test for the mail", ended: false, at: 3)
        transcript.update("Write a test for the", ended: false, at: 3.2)
        transcript.update("", ended: true, at: 3.4)
        XCTAssertEqual(transcript.text, "Write a test for the")
    }

    func testANewRecognitionTaskContinuesTheText() {
        var transcript = DictationTranscript()
        transcript.update("First part", ended: false, at: 1)
        transcript.finishCurrent()
        transcript.finishCurrent()
        transcript.update("First part two", ended: false, at: 1.1)
        XCTAssertEqual(transcript.text, "First part First part two")
    }
}
