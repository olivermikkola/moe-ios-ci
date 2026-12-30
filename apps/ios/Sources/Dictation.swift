import AVFoundation
import Foundation
import MoEKit
import Speech
import UIKit

/// Dictation on the phone, using Apple's on-device recognizer where it is
/// available. Nothing is sent until the composer's Send is tapped.
@MainActor
final class Dictation: ObservableObject {
    @Published var isRecording = false
    @Published var transcript = ""
    @Published var error: String?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let audio = AVAudioEngine()
    private let feed = SpeechFeed()
    private var task: SFSpeechRecognitionTask?
    /// Goes up with every task, so a late result from an old one is ignored.
    private var taskNumber = 0
    private var taskStarted: TimeInterval = 0
    private var words = DictationTranscript()

    deinit {
        // Leaving the chat while recording drops this object without a stop().
        DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = false }
    }

    func toggle() {
        if isRecording { stop() } else { start() }
    }

    func start() {
        error = nil
        transcript = ""
        words = DictationTranscript()
        Task {
            guard await authorized() else {
                error = "Allow Speech Recognition and Microphone in Settings to dictate."
                return
            }
            do {
                try begin()
            } catch let failure {
                error = failure.localizedDescription
                stop()
            }
        }
    }

    private func authorized() async -> Bool {
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
        guard speech else { return false }
        return await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    private func begin() throws {
        stop()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        let input = audio.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1_024, format: input.outputFormat(forBus: 0)) { [feed] buffer, _ in
            feed.append(buffer)
        }
        audio.prepare()
        try audio.start()
        isRecording = true
        // A long message is minutes without a touch, and a locked screen ends it.
        UIApplication.shared.isIdleTimerDisabled = true
        recognize()
    }

    private func recognize() {
        taskNumber += 1
        let number = taskNumber
        taskStarted = ProcessInfo.processInfo.systemUptime
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer?.supportsOnDeviceRecognition == true {
            request.requiresOnDeviceRecognition = true
        }
        feed.use(request)
        task = recognizer?.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let utteranceEnded = result?.speechRecognitionMetadata != nil
            let taskEnded = error != nil || result?.isFinal == true
            Task { @MainActor in
                guard let self, self.isRecording, number == self.taskNumber else { return }
                if let text { self.receive(text, ended: utteranceEnded) }
                if taskEnded { self.continueInNewTask() }
            }
        }
    }

    func receive(_ text: String, ended: Bool, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        words.update(text, ended: ended, at: time)
        transcript = words.text
    }

    /// Apple can end a task while the person is still talking, for example after a
    /// minute of audio or a long silence. Keep listening until they stop it.
    private func continueInNewTask() {
        guard ProcessInfo.processInfo.systemUptime - taskStarted > 1 else {
            stop()
            error = "Dictation stopped. What you said so far is kept."
            return
        }
        words.finishCurrent()
        recognize()
    }

    func stop() {
        if isRecording { UIApplication.shared.isIdleTimerDisabled = false }
        isRecording = false
        taskNumber += 1
        audio.stop()
        audio.inputNode.removeTap(onBus: 0)
        feed.use(nil)
        task?.cancel()
        task = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Hands microphone audio, which arrives on its own thread, to the current request.
private final class SpeechFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func use(_ next: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        defer { lock.unlock() }
        request?.endAudio()
        request = next
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        request?.append(buffer)
    }
}
