import AppKit
import AVFoundation
import CoreMedia
import Foundation
import FreefallClient
import FreefallCore
import ScreenCaptureKit
import Speech

/// Local meeting transcription and extractive notes. All mutable state runs on main.
final class MeetingNotetaker: NSObject, ObservableObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    static let shared = MeetingNotetaker()
    private let privacy: CapturePrivacy

    init(privacy: CapturePrivacy = ConnectorPrivacy.shared) {
        self.privacy = privacy
        super.init()
    }

    struct TranscriptLine: Identifiable, Equatable {
        let id = UUID()
        let speaker: String // "You" | "Meeting"
        let text: String
        let at: Date
    }

    struct FinishedNotes: Equatable {
        let title: String
        let durationSeconds: Int
        let transcript: String
        let summary: String
    }

    @Published var isRecording = false
    @Published private(set) var includeMic = false
    @Published var meetingTitle = "Google Meet"
    @Published var elapsedSeconds = 0
    @Published var liveLines: [TranscriptLine] = []
    @Published var partialMeeting = ""
    @Published var partialYou = ""
    @Published var statusNote = ""
    @Published var finishedNotes: FinishedNotes?

    private var stream: SCStream?
    private let audioEngine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var meetingRequest: SFSpeechAudioBufferRecognitionRequest?
    private var meetingTask: SFSpeechRecognitionTask?
    private var micRequest: SFSpeechAudioBufferRecognitionRequest?
    private var micTask: SFSpeechRecognitionTask?
    private var timer: Timer?
    private var startedAt: Date?
    private var lastCommittedMeeting = ""
    private var lastCommittedYou = ""
    private var lease: (UUID, Int)?
    private var hasTap = false
    private var confirming = false

    /// Validates a Google Meet URL strictly (rejects arbitrary schemes or non-Meet hosts).
    static func extractMeetURL(from raw: String) -> URL? {
        guard let rx = try? NSRegularExpression(pattern: #"https?://meet\.google\.com/[a-z0-9\-?=&_]+"#, options: [.caseInsensitive]) else {
            return nil
        }
        let ns = raw as NSString
        guard let m = rx.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) else { return nil }
        var str = ns.substring(with: m.range)
        if str.lowercased().hasPrefix("http://") {
            str = "https://" + str.dropFirst(7)
        }
        guard let url = URL(string: str), url.host?.lowercased() == "meet.google.com" else { return nil }
        return url
    }

    @MainActor
    func startNotes(title: String = "Meeting", url: URL? = nil) {
        guard !confirming, !isRecording, finishedNotes == nil else { return }
        confirming = true
        defer { confirming = false }
        guard !privacy.active else {
            statusNote = "Close private views before starting Meeting Notes."
            return
        }
        let alert = NSAlert()
        alert.messageText = "Start local Meeting Notes?"
        alert.informativeText = "This captures audio from ALL apps. Get agreement from everyone first. Transcription and summaries stay on this Mac. Save or share only after review."
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Include my microphone"
        alert.suppressionButton?.state = .off
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Start Notes")
        guard alert.runModal() == .alertSecondButtonReturn, UserGesture.valid,
              let ticket = privacy.reserveNotes() else { return }
        lease = ticket
        includeMic = alert.suppressionButton?.state == .on
        if let url, url.scheme == "https", url.host?.lowercased() == "meet.google.com" {
            NSWorkspace.shared.open(url)
        }
        isRecording = true
        startTimer()
        meetingTitle = title
        finishedNotes = nil
        liveLines.removeAll()
        partialMeeting = ""
        partialYou = ""
        lastCommittedMeeting = ""
        lastCommittedYou = ""
        elapsedSeconds = 0
        startedAt = Date()
        statusNote = "Waiting for permissions…"
        Task { @MainActor in
            let auth = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            guard self.accepts(ticket) else { return }
            guard auth == .authorized,
                  let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
                  recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
                self.fail("Allow Speech Recognition and enable on-device English recognition.")
                return
            }
            self.recognizer = recognizer
            if self.includeMic {
                let allowed = await AVCaptureDevice.requestAccess(for: .audio)
                guard self.accepts(ticket) else { return }
                guard allowed else { self.fail("Microphone permission denied."); return }
            }
            self.startSystemAudioCapture(ticket)
        }
    }

    private func accepts(_ ticket: (UUID, Int)) -> Bool {
        isRecording && lease?.0 == ticket.0 && privacy.permitsNotes(ticket)
    }

    private func fail(_ message: String) {
        stopNotes()
        statusNote = message
    }

    func stopNotes() {
        guard isRecording else { return }
        isRecording = false
        timer?.invalidate()
        timer = nil

        // Commit any remaining partial text cleanly.
        if !partialMeeting.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            commitLine(speaker: "Meeting", text: partialMeeting)
            partialMeeting = ""
        }
        if !partialYou.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            commitLine(speaker: "You", text: partialYou)
            partialYou = ""
        }

        // Stop recognition tasks & audio streams.
        meetingRequest?.endAudio()
        meetingTask?.cancel()
        meetingRequest = nil
        meetingTask = nil

        if hasTap {
            audioEngine.inputNode.removeTap(onBus: 0)
            hasTap = false
        }
        audioEngine.stop()
        micRequest?.endAudio()
        micTask?.cancel()
        micRequest = nil
        micTask = nil
        let s = stream
        stream = nil
        if let s {
            Task { try? await s.stopCapture() }
        }

        let duration = max(1, elapsedSeconds)
        let transcript = formattedTranscript()
        if transcript.isEmpty {
            dismissNotes()
            statusNote = "No speech was captured. Make sure Screen Recording & Speech permissions are enabled."
            return
        }

        // Extractive summary stays in this process.
        let localSummary = Self.localSummary(liveLines.map(\.text))
        let initial = FinishedNotes(
            title: meetingTitle,
            durationSeconds: duration,
            transcript: transcript,
            summary: localSummary.isEmpty ? "Transcript captured (\(liveLines.count) lines)." : localSummary
        )
        finishedNotes = initial
        statusNote = "Local summary only. Review before saving or sharing."
    }

    static func localSummary(_ turns: [String]) -> String {
        let opening = WorkspaceText.summary(turns.joined(separator: " "))
        var sections = opening.isEmpty ? [] : ["Opening points\n" + opening]
        for (label, pattern) in [
            ("Possible decisions", #"(?i)\b(agreed|decided|approved|confirmed|decision)\b"#),
            ("Possible actions", #"(?i)\b(action item|follow up|need to|will|due by|deadline)\b"#)
        ] {
            let matches = turns.filter { $0.range(of: pattern, options: .regularExpression) != nil }
            if !matches.isEmpty {
                sections.append(label + "\n" + matches.suffix(5).map { "• " + String($0.prefix(320)) }.joined(separator: "\n"))
            }
        }
        return sections.joined(separator: "\n\n")
    }

    func dismissNotes() {
        guard !isRecording else { return }
        finishedNotes = nil
        liveLines.removeAll()
        partialMeeting = ""
        partialYou = ""
        lastCommittedMeeting = ""
        lastCommittedYou = ""
        statusNote = ""
        if let lease { privacy.end(lease.0) }
        lease = nil
    }

    func formattedTranscript() -> String {
        let df = DateFormatter(); df.dateFormat = "HH:mm:ss"
        return liveLines.map { "[\(df.string(from: $0.at))] \($0.speaker): \($0.text)" }.joined(separator: "\n")
    }

    // MARK: - ScreenCaptureKit System Audio Capture

    private func startSystemAudioCapture(_ ticket: (UUID, Int)) {
        Task { @MainActor in
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                guard self.accepts(ticket) else { return }
                guard let display = content.displays.first else {
                    self.fail("No display found for system audio capture.")
                    return
                }
                let filter = SCContentFilter(display: display, excludingWindows: [])
                let cfg = SCStreamConfiguration()
                cfg.width = 2
                cfg.height = 2
                cfg.minimumFrameInterval = CMTime(value: 1, timescale: 1)
                cfg.capturesAudio = true
                cfg.excludesCurrentProcessAudio = true
                cfg.sampleRate = 16_000
                cfg.channelCount = 1

                let scStream = SCStream(filter: filter, configuration: cfg, delegate: self)
                try scStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: .main)
                try await scStream.startCapture()
                guard self.accepts(ticket) else {
                    try? await scStream.stopCapture()
                    return
                }
                self.stream = scStream
                self.startRecognition(ticket, mic: false)
                if self.includeMic { try self.startMicCapture(ticket) }
                self.statusNote = "Listening locally. Stop to review."
            } catch {
                if self.accepts(ticket) { self.fail("Capture failed. Check Screen Recording and audio permissions.") }
            }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async {
            if self.stream === stream { self.fail("System audio capture stopped.") }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard self.stream === stream, let lease, accepts(lease),
              type == .audio, CMSampleBufferDataIsReady(sampleBuffer) else { return }
        meetingRequest?.appendAudioSampleBuffer(sampleBuffer)
    }

    private func startRecognition(_ ticket: (UUID, Int), mic: Bool) {
        guard let recognizer, accepts(ticket) else { return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = true
        if mic { micRequest = req } else { meetingRequest = req }
        let task = recognizer.recognitionTask(with: req) { [weak self, weak req] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal == true
            DispatchQueue.main.async {
                guard let self, let req, self.accepts(ticket),
                      (mic ? self.micRequest : self.meetingRequest) === req else { return }
                if let text {
                    if mic { self.partialYou = text } else { self.partialMeeting = text }
                }
                if error != nil {
                    self.fail("On-device transcription stopped. Notes may be incomplete.")
                } else if final {
                    self.commitLine(speaker: mic ? "You" : "Meeting", text: mic ? self.partialYou : self.partialMeeting)
                    if mic {
                        self.partialYou = ""
                        self.audioEngine.inputNode.removeTap(onBus: 0)
                        self.hasTap = false
                        self.audioEngine.stop()
                        do { try self.startMicCapture(ticket) }
                        catch { self.fail("Microphone stopped.") }
                    } else {
                        self.partialMeeting = ""
                        self.startRecognition(ticket, mic: false)
                    }
                }
            }
        }
        if mic { micTask = task } else { meetingTask = task }
    }

    private func startMicCapture(_ ticket: (UUID, Int)) throws {
        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.featureUnsupported) }
        startRecognition(ticket, mic: true)
        guard let req = micRequest else { throw CocoaError(.featureUnsupported) }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak req, privacy] buffer, _ in
            if privacy.permitsNotes(ticket) { req?.append(buffer) }
        }
        hasTap = true
        audioEngine.prepare()
        try audioEngine.start()
    }

    private func commitLine(speaker: String, text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2 else { return }
        if speaker == "Meeting" {
            guard clean != lastCommittedMeeting else { return }
            lastCommittedMeeting = clean
        } else {
            guard clean != lastCommittedYou else { return }
            lastCommittedYou = clean
        }
        liveLines.append(TranscriptLine(speaker: speaker, text: clean, at: Date()))

    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self, let startedAt = self.startedAt else { return }
            DispatchQueue.main.async {
                guard self.isRecording, let lease = self.lease else { return }
                guard self.accepts(lease) else {
                    self.fail("Notes stopped because a private view opened.")
                    return
                }
                self.elapsedSeconds = Int(Date().timeIntervalSince(startedAt))
            }
        }
    }

    static func formatDuration(_ secs: Int) -> String {
        let m = secs / 60
        let s = secs % 60
        return String(format: "%d:%02d", m, s)
    }
}
