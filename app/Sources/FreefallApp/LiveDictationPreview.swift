import AVFoundation
import Foundation
import Speech

/// On-device word-by-word live dictation preview using Apple's Speech framework.
/// Consumes the same 24 kHz mono Int16 PCM chunks already captured by `mic.onChunk`
/// so it never opens a second microphone stream. Keeps Voice Lock and `parakeet:v3`
/// as the final accurate recognizer when the user finishes speaking.
final class LiveDictationPreview {
    private let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 1, interleaved: true)!
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var active = false

    private var contextualWords: [String] = []

    func start(contextualWords: [String] = [], onPartial: @escaping @Sendable (String) -> Void) {
        self.contextualWords = contextualWords
        stop()
        // Unbundled processes cannot legally request Speech access. macOS aborts them.
        guard Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil else { return }
        let status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined {
            SFSpeechRecognizer.requestAuthorization { [weak self] auth in
                guard auth == .authorized else { return }
                DispatchQueue.main.async {
                    self?.beginSession(onPartial: onPartial)
                }
            }
            return
        }
        guard status == .authorized else { return }
        beginSession(onPartial: onPartial)
    }

    private func beginSession(onPartial: @escaping @Sendable (String) -> Void) {
        guard let rec = SFSpeechRecognizer(locale: .current), rec.isAvailable else { return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.taskHint = .dictation
        if #available(macOS 13.0, *) {
            req.addsPunctuation = true
        }
        if !contextualWords.isEmpty {
            req.contextualStrings = Array(Set(contextualWords)).prefix(80).map { $0 }
        }
        // Never fall back to cloud transcription while the user dictates private commands.
        guard rec.supportsOnDeviceRecognition else { return }
        req.requiresOnDeviceRecognition = true
        recognizer = rec
        request = req
        active = true

        task = rec.recognitionTask(with: req) { [weak self] result, error in
            if let error {
                // Ignore cancellation errors during normal resets; log nothing noisy.
                let ns = error as NSError
                if ns.code == 216 || ns.code == 301 { return }
                _ = self
                return
            }
            guard let text = result?.bestTranscription.formattedString else { return }
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return }
            DispatchQueue.main.async {
                onPartial(clean)
            }
        }
    }

    func feed(_ pcmData: Data) {
        guard active, let req = request, !pcmData.isEmpty else { return }
        let frameCount = UInt32(pcmData.count / MemoryLayout<Int16>.size)
        guard frameCount > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else { return }
        buffer.frameLength = frameCount
        guard let dst = buffer.int16ChannelData?[0] else { return }
        pcmData.withUnsafeBytes { raw in
            guard let src = raw.bindMemory(to: Int16.self).baseAddress else { return }
            dst.update(from: src, count: Int(frameCount))
        }
        req.append(buffer)
    }

    func stop() {
        active = false
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        recognizer = nil
    }
}
