import AppKit
import AVFoundation
import Foundation
import FreefallClient
import FreefallCore
import SwiftUI

/// Manages a Gemini Live–style voice call with Matry.
///
/// Uses a **single** voice engine throughout the call (Kokoro-82M neural voice
/// when enabled & downloaded, or the user's chosen Siri/macOS natural voice —
/// never overlapping with `ClientSession.speaker`).
final class LiveCallController: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    enum Engine: String {
        case none
        case duplex   // Native Gemini Live / OpenAI Realtime
        case keyless  // ChatGPT Plan / Local Ollama + on-device speech + Kokoro/Siri voice
    }

    enum Phase: Equatable {
        case idle
        case listening
        case thinking
        case working
        case speaking
    }

    @Published var isActive = false
    @Published var engine: Engine = .none
    @Published var phase: Phase = .idle
    @Published var isMuted = false
    @Published var caption = ""
    @Published var audioLevel: Double = 0

    var badgeText: String {
        switch engine {
        case .duplex: return "Gemini Live"
        case .keyless: return "Live Call"
        case .none: return "Call"
        }
    }

    private let synthesizer = AVSpeechSynthesizer()
    private let neural = NeuralVoiceEngine.shared
    private var previousVoiceOn: Bool?
    private var silenceWork: DispatchWorkItem?
    private var progressWorks: [DispatchWorkItem] = []
    private var pendingVoiceAskID: String?
    private var qaWaitWork: DispatchWorkItem?
    private var utteranceBuffer = ""
    private var awaitingTaskCompletion = false
    private weak var state: AppState?
    private var phraseCounter = 0
    private var bargeFrames = 0

    override init() {
        super.init()
        synthesizer.delegate = self
        neural.onFinishedSpeaking = { [weak self] in
            self?.finishSpeaking()
        }
    }

    func attach(to state: AppState) {
        self.state = state
    }

    // MARK: - Lifecycle

    var hasDuplexKey: Bool {
        guard let state else { return false }
        let spec = LiveProviders.forApp(state.liveProvider).lowercased()
        if spec.contains("openai") || spec.contains("realtime") {
            return state.keyIsSaved("OPENAI_API_KEY")
        }
        return state.keyIsSaved("GEMINI_API_KEY")
    }

    func toggleCall() {
        if isActive { endCall() } else { startCall() }
    }

    func startCall() {
        guard let state, !isActive, !MeetingNotetaker.shared.isRecording else { return }
        previousVoiceOn = state.voiceOn
        state.voiceOn = true
        // Silence any queued ClientSession speaker line immediately so only one voice speaks.
        state.session?.stopSpeaking()
        isActive = true
        isMuted = false
        phase = .listening
        caption = "Listening..."
        utteranceBuffer = ""
        awaitingTaskCompletion = false
        bargeFrames = 0
        SuperMindController.shared.resetCallTranscript()

        // Route private connector commands locally before any cloud model.
        if hasDuplexKey && !state.voiceLocal && state.speechModel.isEmpty && !GoogleKeychain().hasSession {
            engine = .duplex
            state.setLive(true)
            speak(SubconsciousContext.greeting(for: state.memory.contents.profile))
        } else {
            engine = .keyless
            // Pre-warm Kokoro model + short human fillers so replies start instantaneously.
            if state.neuralVoiceEnabled {
                let speed = 0.88 + state.voiceRate * 0.28
                neural.prewarm(voice: state.neuralVoiceName, speed: speed)
            }
            state.startKeylessCallMic()
            speak(SubconsciousContext.greeting(for: state.memory.contents.profile))
        }
    }

    func endCall(sayGoodbye: Bool = false) {
        guard isActive else { return }
        cancelSilenceTimer()
        cancelProgressUpdates()
        qaWaitWork?.cancel()
        qaWaitWork = nil
        pendingVoiceAskID = nil
        if sayGoodbye {
            speak(nextVariant(["Alright, talk soon.", "Sounds good, bye.", "Catch you later."]))
        } else {
            stopSpeakingNow()
        }
        if let state {
            if engine == .duplex {
                state.setLive(false)
            } else {
                state.stopKeylessCallMic()
            }
            if let prev = previousVoiceOn {
                state.voiceOn = prev
                previousVoiceOn = nil
            }
        }
        isActive = false
        engine = .none
        phase = .idle
        caption = ""
        audioLevel = 0
        utteranceBuffer = ""
        awaitingTaskCompletion = false
    }

    func toggleMute() {
        isMuted.toggle()
        if isMuted {
            cancelSilenceTimer()
            caption = "Muted"
            audioLevel = 0
        } else if isActive {
            caption = "Listening..."
            if phase != .working { phase = .listening }
        }
    }

    // MARK: - Audio & Transcript (Keyless Mode)

    func handleMicLevel(_ level: Double) {
        guard isActive, !isMuted else {
            audioLevel = 0
            return
        }
        DispatchQueue.main.async {
            self.audioLevel = min(1, max(0, level))
            // Barge-in: if user speaks over Matry, immediately stop whichever engine is talking.
            let talking = self.synthesizer.isSpeaking || self.neural.isSpeaking
            if self.engine == .keyless && talking {
                if level > 0.24 {
                    self.bargeFrames += 1
                    if self.bargeFrames >= 3 {
                        self.stopSpeakingNow()
                        self.phase = .listening
                        self.caption = "Listening..."
                        self.bargeFrames = 0
                    }
                } else {
                    self.bargeFrames = 0
                }
            }
        }
    }

    func handlePartialTranscript(_ text: String) {
        guard isActive, engine == .keyless, !isMuted else { return }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        utteranceBuffer = clean
        caption = clean
        if phase != .working { phase = .listening }
        scheduleSilenceSubmit()
    }

    private func scheduleSilenceSubmit() {
        cancelSilenceTimer()
        let delay = Self.smartSilenceDelay(for: utteranceBuffer)
        let work = DispatchWorkItem { [weak self] in
            self?.commitUtterance()
        }
        silenceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Adaptive pause detection so thinking mid-sentence never cuts off a long prompt,
    /// while quick commands like "stop" or "open Safari" still feel snappy.
    static func smartSilenceDelay(for text: String) -> Double {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: ".,!?"))
        let words = lower.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let last = words.last else { return 1.45 }

        // 1. Instant short control commands stay crisp.
        let instantControls: Set<String> = ["stop", "cancel", "mute", "hello", "hi", "hey", "bye"]
        if words.count <= 2 && instantControls.contains(last) {
            return 0.85
        }
        if words.count <= 4 && (lower.contains("stop right now") || lower.contains("end call")
                                || lower.contains("drive mode") || lower.contains("background mode")
                                || lower.contains("what time is it")) {
            return 0.90
        }

        // 2. Trailing connectors / fillers mean the user is pausing to think — wait longer!
        let trailingWaitWords: Set<String> = [
            "and", "or", "but", "so", "because", "then", "also", "like",
            "uh", "um", "umm", "er", "ah", "hmm", "well", "okay", "ok",
            "wait", "actually", "maybe", "to", "for", "with", "in", "on",
            "at", "of", "the", "a", "an", "that", "which", "who", "where",
            "if", "when", "saying", "named", "called",
        ]
        if trimmed.hasSuffix(",") || trimmed.hasSuffix("...") || trimmed.hasSuffix("—")
            || trailingWaitWords.contains(last) {
            return 3.20
        }

        // 3. Long multi-clause prompt — give extra thinking time before submitting.
        if words.count >= 8 && !trimmed.hasSuffix("?") {
            return 2.25
        }

        // 4. Normal sentence.
        return 1.45
    }

    private func cancelSilenceTimer() {
        silenceWork?.cancel()
        silenceWork = nil
    }

    private func commitUtterance() {
        guard isActive, engine == .keyless, !isMuted else { return }
        let text = utteranceBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        utteranceBuffer = ""
        state?.resetKeylessCallTranscript()
        guard text.count >= 2 else { return }
        handleSpokenCommand(text)
    }

    // MARK: - Voice Commands & Natural Human Conversation

    func handleSpokenCommand(_ raw: String) {
        guard let state else { return }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        caption = text
        let intent = VoiceIntentRouter.route(text)
        if state.companion.memoryEnabled && !ConnectorPrivacy.active && text.count >= 4 && !intent.isConnector && intent != .mindSave {
            SuperMindController.shared.recordCallTurn(role: "You", text: text)
        }

        if intent.isConnector {
            state.connectorCommand(text, lane: intent, spoken: true)
            return
        }

        // 0. If Matry asked whether to use an installed IDE or write code directly,
        // resolve the user's spoken reply right away.
        if let pending = state.pendingBuild {
            if matchesAny(lower, ["cancel", "never mind", "nevermind", "forget it", "no thanks", "don't build"]) {
                state.cancelPendingBuild()
                return
            }
            for ide in pending.ides {
                let ideLower = ide.name.lowercased()
                let aliases: [String]
                if ideLower == "vs code" {
                    aliases = ["vs code", "vscode", "visual studio", "code"]
                } else {
                    aliases = [ideLower]
                }
                if aliases.contains(where: { lower.contains($0) }) {
                    state.chooseBuildIDE(ide)
                    return
                }
            }
            if matchesAny(lower, ["use the ide", "open it there", "open in ide", "hand it off", "communicate", "use ide"]) {
                if let first = pending.ides.first {
                    state.chooseBuildIDE(first)
                    return
                }
            }
            if matchesAny(lower, ["write it", "you write", "yourself", "directly", "write code", "write the code", "do it yourself", "matry"]) {
                state.chooseBuildDirect()
                return
            }
        }

        // 1. Continuous personal learning (name, friend, alias, favorite, fact)
        let learnedNote = MemoryLearner.learn(from: text, into: state.memory)
        if learnedNote != nil {
            state.sendMemory()
        }

        // 2. Emotional mood check (sad / frustrated / stressed / tired / happy)
        let mood = MoodEngine.detect(in: text)

        // 3. Hang up
        if matchesAny(lower, ["hang up", "end call", "end the call", "bye matry", "goodbye matry", "stop the call"]) {
            endCall(sayGoodbye: true)
            return
        }

        // 4. Instant Stop (stops active build OR active desktop task)
        if lower == "stop" || matchesAny(lower, ["stop right now", "stop it", "stop building", "stop coding", "cancel task", "stop working", "cancel it", "hold on stop"]) {
            cancelProgressUpdates()
            if state.isBuilding {
                state.cancelActiveBuild()
                phase = .listening
                return
            }
            state.stopCurrentTask()
            awaitingTaskCompletion = false
            phase = .listening
            caption = "Stopped"
            speak(nextVariant(["Stopped.", "Okay, stopped.", "Paused it. What next?"]))
            return
        }

        // 5. Switch to Drive mode
        if matchesAny(lower, [
            "show me the screen", "show me on screen", "do it in front of me",
            "switch to drive", "drive mode", "drive it", "show my screen",
            "change to drive", "turn on drive",
        ]) {
            if state.driveConsent {
                state.mode = .drive
                state.session?.setMode(.drive)
                caption = "Drive mode"
                speak("Switching to drive mode so you can watch.")
            } else {
                caption = "Drive permission needed"
                speak("Please turn on Drive permission in Settings first.")
            }
            if text.split(separator: " ").count <= 8 { return }
        }

        // 6. Switch to Background mode
        if matchesAny(lower, [
            "in the background", "switch to background", "background mode",
            "work in background", "do it quietly", "hide it", "change to background",
        ]) {
            state.mode = .background
            state.session?.setMode(.background)
            caption = "Background mode"
            speak("Sure, moving to the background.")
            if text.split(separator: " ").count <= 8 { return }
        }

        // 7. Empathetic check-in / joke / comfort (no task attached)
        if let empathetic = MoodEngine.empatheticCheckInReply(mood: mood, text: text, profile: state.memory.contents.profile) {
            caption = learnedNote ?? empathetic
            speak(empathetic)
            return
        }

        // 8. Pure self-introduction / fact taught ("My name is Alex", "My best friend is Jamie")
        if let note = learnedNote,
           !matchesAny(lower, ["open ", "send ", "play ", "scroll ", "search ", "write ", "note ", "click ", "close "]),
           !lower.hasSuffix("?") {
            caption = note
            let addr = state.memory.contents.profile.preferredAddress
            let reply = addr.isEmpty ? "Got it, I'll remember that." : "Got it, \(addr)—I'll remember that."
            speak(reply)
            return
        }

        // 9. Instant 0 ms local answers (time, date, day, greetings, simple math) — NO LLM wait!
        if let instant = SubconsciousContext.instantAnswer(for: text, profile: state.memory.contents.profile) {
            caption = instant
            speak(instant)
            return
        }

        // 10. Simple greeting / check-in (personalized with name + time of day)
        if matchesAny(lower, ["hello", "hey matry", "hi matry", "are you listening", "can you hear me", "you there"])
            && text.split(separator: " ").count <= 5 {
            speak(SubconsciousContext.greeting(for: state.memory.contents.profile))
            return
        }

        // 10. Resolve known friends/aliases ("Jaime" -> "Jamie") before routing or acting
        let resolved = state.memory.resolvePeople(in: text)
        let effectiveText = resolved.rewritten
        if let note = learnedNote {
            caption = note
        }

        // 10.5 Direct local folder & latest-PDF helper (never fails through GUI clicking!)
        if let folderReply = state.handleDirectFolderCommand(effectiveText) {
            caption = folderReply
            speak(folderReply)
            return
        }

        // 11. Smart 7-lane Voice Router (with PDF/file attachment awareness)
        let moodHint = MoodEngine.promptHint(mood: mood, profile: state.memory.contents.profile)
        let route = VoiceIntentRouter.route(effectiveText)
        if let doc = state.attachedDocument, (route == .answer || route == .screenAnswer || state.isDocumentQuery(effectiveText)) && route != .build && route != .buildFromScreen {
            phase = .thinking
            caption = "Reading \(doc.name)..."
            askDirectQuestion("\(effectiveText)\n\n\(doc.promptBlock)", withScreen: false, moodHint: moodHint)
            return
        }
        switch route {
        case .answer:
            askDirectQuestion(effectiveText, withScreen: false, moodHint: moodHint)
        case .screenAnswer:
            askDirectQuestion(effectiveText, withScreen: true, moodHint: moodHint)
        case .build:
            phase = .thinking
            caption = "Checking coding tools..."
            state.beginBuildRequest(state.withAttachment(effectiveText))
        case .buildEdit:
            phase = .working
            caption = "Updating your project..."
            state.editActiveProject(state.withAttachment(effectiveText))
        case .buildUndo:
            caption = "Reverting last change..."
            state.undoLastBuildChange()
        case .buildStatus:
            let reply = state.buildStatusSummary()
            caption = reply
            speak(reply)
        case .workspaceInfo:
            let reply = state.workspaceInfoReply()
            caption = reply
            speak(reply)
        case .meetingStart:
            let msg = "End Live Call, then choose Meeting Notes in Matry to confirm local capture."
            caption = msg
            speak(msg)
        case .meetingStop:
            state.stopMeetingNotes()
            caption = "Check Matry for local notes."
        case .mindSave:
            guard state.companion.memoryEnabled, state.session?.canAccessMind == true, !ConnectorPrivacy.active else {
                caption = "Memory unavailable. Check Memory & You."
                return
            }
            if let payload = SuperMindController.shared.resolveSavePayload(from: effectiveText) {
                state.session?.saveMind(body: payload.body, category: payload.category, title: payload.title, source: "call", pinned: payload.pinned)
            } else {
                let msg = "I don't have a summary or call note to save yet. Tell me what you want me to remember."
                caption = msg
                speak(msg)
            }
        case .mindRecall:
            guard state.companion.memoryEnabled, state.session?.canAccessMind == true, !ConnectorPrivacy.active else {
                caption = "Memory unavailable. Check Memory & You."
                return
            }
            caption = "Searching Super Mind..."
            state.session?.recallMind(query: effectiveText)
        case .calendarRead, .calendarCreate, .mailRead, .mailCompose, .googleFiles, .googleMeet:
            state.connectorCommand(text, lane: route, spoken: true)
        case .buildFromScreen:
            phase = .working
            caption = "Building from UI reference..."
            state.startDirectBuild(prompt: state.withAttachment(effectiveText), useScreenRef: true)
        case .openPreview:
            caption = "Opening live preview..."
            state.openPreview()
        case .findReference:
            caption = "Opening Pinterest UI references..."
            state.findUIReference(effectiveText)
        case .stopPreview:
            state.stopPreviewServer()
        case .action:
            phase = .working
            awaitingTaskCompletion = true
            var actionText = effectiveText
            if let first = resolved.matched.first, !first.preferredApp.isEmpty,
               matchesAny(lower, ["message", "send", "text", "reply"]),
               !lower.contains(first.preferredApp.lowercased()) {
                actionText += " (using \(first.preferredApp))"
            }
            speak(contextualAck(for: effectiveText))
            scheduleProgressUpdates()
            state.sendFromCall(actionText)
        }
    }

    private func askDirectQuestion(_ text: String, withScreen: Bool, moodHint: String = "") {
        guard let state else { return }
        guard let session = state.session, state.status == .connected else {
            caption = "Brain not connected"
            speak("I'm still connecting. Try again in a moment.")
            return
        }
        let askID = UUID().uuidString
        pendingVoiceAskID = askID
        qaWaitWork?.cancel()
        phase = .thinking
        caption = withScreen ? "Checking your screen..." : "Thinking..."

        // Brief instant human filler ("Hmm...", "Haa, one second.") while the LLM thinks —
        // zero awkward dead silence! Cancelled immediately if the answer arrives faster.
        let wait = DispatchWorkItem { [weak self] in
            guard let self, self.isActive, self.pendingVoiceAskID == askID else { return }
            self.speak(withScreen
                       ? "Hmm... let me look at that."
                       : self.nextVariant(["Hmm...", "Haa, one second.", "Uh-huh, let me check."]))
        }
        qaWaitWork = wait
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: wait)

        let recall = state.companion.memoryEnabled && !ConnectorPrivacy.active
            && UserDefaults.standard.bool(forKey: "matry.localMindRecall")
        session.askVoice(text, screen: withScreen, moodHint: moodHint, askID: askID, recallMind: recall)
    }

    func handleVoiceAnswer(askID: String, text: String, ok: Bool, screen: Bool) {
        guard isActive, pendingVoiceAskID == askID else { return }
        pendingVoiceAskID = nil
        qaWaitWork?.cancel()
        qaWaitWork = nil
        if ok && !text.isEmpty {
            caption = text
            speak(text)
        } else {
            caption = "Couldn't answer that"
            speak(screen
                  ? "I couldn't quite read what's on the screen."
                  : "Sorry, I couldn't answer that right now.")
        }
    }

    func handleTaskUpdated(_ t: TaskUpdated, answerText: String? = nil, onNotify: ((String) -> Void)? = nil) {
        guard isActive, engine == .keyless else {
            if t.state == "done" {
                let fallback = answerText?.trimmingCharacters(in: .whitespacesAndNewlines)
                onNotify?(fallback?.isEmpty == false ? fallback! : TaskNotifier.summaryBody(for: t))
            }
            return
        }
        if t.state == "active" {
            phase = .working
            return
        }
        cancelProgressUpdates()
        if t.state == "done" {
            awaitingTaskCompletion = false
            let cleanedAnswer = answerText?.trimmingCharacters(in: .whitespacesAndNewlines)
            let displaySummary: String
            let spokenSummary: String
            if let ans = cleanedAnswer, !ans.isEmpty {
                displaySummary = ans
                spokenSummary = Self.formatForSpeech(ans)
            } else {
                displaySummary = contextualDone(for: t)
                spokenSummary = displaySummary
            }
            caption = displaySummary
            // Synchronize notification EXACTLY with the moment Matry starts speaking!
            var notified = false
            let fireNotify = {
                guard !notified else { return }
                notified = true
                onNotify?(displaySummary)
            }
            // Safety fallback so a notification is never dropped if TTS lags.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) { fireNotify() }
            speak(spokenSummary, onStarted: fireNotify)
        } else if t.state == "stopped" {
            awaitingTaskCompletion = false
            phase = .listening
            caption = "Stopped — listening..."
        }
    }

    /// Formats written summaries cleanly for natural spoken playback.
    static func formatForSpeech(_ raw: String) -> String {
        var s = raw
            .replacingOccurrences(of: "\\n", with: ". ")
            .replacingOccurrences(of: "\n+", with: ". ", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "•", with: ", ")
            .replacingOccurrences(of: "/month", with: " per month")
            .replacingOccurrences(of: "/mo", with: " per month")
            .replacingOccurrences(of: "₹", with: "rupees ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\.\\s*\\.", with: ".", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count > 420 {
            if let cut = s.prefix(420).lastIndex(of: ".") {
                s = String(s[...cut])
            } else {
                s = String(s.prefix(420))
            }
        }
        return s
    }

    func handleModeChanged(_ modeRaw: String) {
        guard let state, let newMode = InputMode(rawValue: modeRaw) else { return }
        if state.mode != newMode {
            state.mode = newMode
        }
        if isActive {
            caption = newMode == .drive ? "Drive mode (visible)" : "Background mode"
        }
    }

    // MARK: - Natural phrasing

    private func contextualAck(for text: String) -> String {
        let lower = text.lowercased()
        if lower.contains("open ") || lower.contains("launch ") {
            if let app = extractTargetApp(from: lower) {
                return nextVariant(["Opening \(app).", "Sure, bringing up \(app).", "On it, opening \(app)."])
            }
            return nextVariant(["Opening that now.", "Sure, bringing it up."])
        }
        if lower.contains("search") || lower.contains("find") || lower.contains("look up") || lower.contains("cheapest") {
            return nextVariant(["Let me look that up.", "Searching for that now.", "Sure, checking that."])
        }
        if lower.contains("note") || lower.contains("write") || lower.contains("type") {
            return nextVariant(["Sure, writing that down.", "Okay, adding that now."])
        }
        if lower.contains("send") || lower.contains("message") || lower.contains("whatsapp") || lower.contains("reply") {
            return nextVariant(["Okay, pulling that up.", "Sure, getting that ready for you."])
        }
        if lower.contains("skip") || lower.contains("play") || lower.contains("pause") || lower.contains("close") {
            return nextVariant(["Got it.", "Okay.", "Sure."])
        }
        return nextVariant(["Okay, on it.", "Sure, handling that.", "Got it, give me a second."])
    }

    private func contextualDone(for task: TaskUpdated) -> String {
        let internalPrefixes = ["auto-open:", "auto-open skipped:", "retrying once", "instant:"]
        let usefulNote = task.notes?.reversed().first(where: { n in
            let t = n.trimmingCharacters(in: .whitespacesAndNewlines)
            return !t.isEmpty && !internalPrefixes.contains(where: { t.lowercased().hasPrefix($0) })
        })?.trimmingCharacters(in: .whitespacesAndNewlines)

        if let note = usefulNote, note.count <= 90, !note.lowercased().contains("task stopped") {
            return "Done. \(note)"
        }
        let lower = task.title.lowercased()
        if lower.contains("open ") {
            if let app = extractTargetApp(from: lower) {
                return nextVariant(["Done, \(app) is open.", "\(app) is up now. Anything else?"])
            }
        }
        return nextVariant(["All done.", "Finished. What would you like next?", "That's done."])
    }

    private func extractTargetApp(from lower: String) -> String? {
        let known = [
            "whatsapp": "WhatsApp", "safari": "Safari", "chrome": "Chrome",
            "notes": "Notes", "messages": "Messages", "mail": "Mail",
            "spotify": "Spotify", "youtube": "YouTube", "finder": "Finder",
            "settings": "Settings", "slack": "Slack", "discord": "Discord",
            "calendar": "Calendar", "music": "Music", "terminal": "Terminal",
        ]
        for (key, display) in known where lower.contains(key) { return display }
        return nil
    }

    private func scheduleProgressUpdates() {
        cancelProgressUpdates()
        let first = DispatchWorkItem { [weak self] in
            guard let self, self.isActive, self.awaitingTaskCompletion else { return }
            self.speak(self.nextVariant([
                "Wait, I'm still working on it. It'll be done in a moment.",
                "Still working through this—almost there.",
                "Hang on, taking a few seconds. I'll tell you when it's done.",
            ]))
        }
        let second = DispatchWorkItem { [weak self] in
            guard let self, self.isActive, self.awaitingTaskCompletion else { return }
            self.speak("This one is taking a little longer. I'm still on it.")
        }
        progressWorks = [first, second]
        DispatchQueue.main.asyncAfter(deadline: .now() + 7.5, execute: first)
        DispatchQueue.main.asyncAfter(deadline: .now() + 20.0, execute: second)
    }

    private func cancelProgressUpdates() {
        progressWorks.forEach { $0.cancel() }
        progressWorks.removeAll()
    }

    private func nextVariant(_ list: [String]) -> String {
        let item = list[phraseCounter % list.count]
        phraseCounter += 1
        return item
    }

    // MARK: - Single Unified Speech Output

    func speak(_ text: String, onStarted: (() -> Void)? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            onStarted?()
            return
        }
        stopSpeakingNow()
        phase = .speaking
        if state?.companion.memoryEnabled == true && !ConnectorPrivacy.active && trimmed.count >= 10 {
            SuperMindController.shared.recordCallTurn(role: "Matry", text: trimmed)
            SuperMindController.shared.recordSummary(trimmed)
        }

        let useKokoro = (state?.neuralVoiceEnabled ?? true) && neural.isInstalled
        if useKokoro {
            let voiceID = state?.neuralVoiceName ?? "af_heart"
            let rate = 0.88 + (state?.voiceRate ?? 0.5) * 0.28 // 0.5 -> ~1.02x natural pace
            neural.speak(trimmed, voice: voiceID, speed: rate, onFallback: { [weak self] in
                onStarted?()
                self?.speakSystem(trimmed)
            }, onStarted: onStarted)
        } else {
            onStarted?()
            speakSystem(trimmed)
        }
    }

    private func speakSystem(_ text: String) {
        let u = AVSpeechUtterance(string: text)
        if let id = state?.voiceName, !id.isEmpty, let chosen = AVSpeechSynthesisVoice(identifier: id) {
            u.voice = chosen
        } else {
            u.voice = SystemSpeech.bestInstalledVoice()
        }
        let r = state?.voiceRate ?? 0.5
        let lo = Double(AVSpeechUtteranceMinimumSpeechRate)
        let hi = Double(AVSpeechUtteranceMaximumSpeechRate)
        u.rate = Float(lo + (hi - lo) * min(1, max(0, r)))
        u.pitchMultiplier = 1.02
        u.volume = 0.95
        synthesizer.speak(u)
    }

    private func stopSpeakingNow() {
        neural.stop()
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    private func finishSpeaking() {
        DispatchQueue.main.async {
            if self.isActive && !self.awaitingTaskCompletion {
                self.phase = .listening
                if !self.isMuted { self.caption = "Listening..." }
            } else if self.awaitingTaskCompletion {
                self.phase = .working
            }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finishSpeaking()
    }

    private func matchesAny(_ lower: String, _ phrases: [String]) -> Bool {
        phrases.contains { lower.contains($0) }
    }
}
