import Foundation
import Testing
import FreefallClient
@testable import FreefallApp

@MainActor
struct MeetingPrivacyTests {
    @Test func privateViewPermanentlyInvalidatesActiveCapture() throws {
        let privacy = CapturePrivacy()
        let ticket = try #require(privacy.reserveNotes())
        defer { privacy.end(ticket.0) }
        #expect(privacy.permitsNotes(ticket))
        let other = privacy.begin()
        #expect(!privacy.permitsNotes(ticket))
        privacy.end(other)
        #expect(!privacy.permitsNotes(ticket))
    }

    @Test func privateViewBlocksStartWithoutPrompt() {
        let privacy = CapturePrivacy()
        let hold = privacy.begin()
        defer { privacy.end(hold) }
        let notes = MeetingNotetaker(privacy: privacy)
        notes.startNotes()
        #expect(!notes.isRecording)
        #expect(!notes.includeMic)
        #expect(!notes.statusNote.isEmpty)
    }

    @Test func localSummaryAndDismissal() {
        let notes = MeetingNotetaker()
        notes.isRecording = true
        notes.partialMeeting = "We agreed to meet on Friday."
        notes.stopNotes()
        #expect(notes.finishedNotes?.transcript.contains("Friday") == true)
        notes.dismissNotes()
        #expect(notes.finishedNotes == nil)
        #expect(notes.liveLines.isEmpty)
    }

    @Test func laterDecisionsAreIncludedLocally() {
        let summary = MeetingNotetaker.localSummary(["Hello. Welcome. Thanks.", "We decided on Friday.", "Sam will follow up."])
        #expect(summary.contains("Friday"))
        #expect(summary.contains("Sam"))
    }

    @Test func routeOnlyIntentionalSaves() {
        #expect(VoiceIntentRouter.route("Do not save this call") != .mindSave)
        #expect(VoiceIntentRouter.route("Please remember this summary") == .mindSave)
        #expect(VoiceIntentRouter.route("What do you remember about my business?") == .mindRecall)
        #expect(VoiceIntentRouter.route("Stop meeting notes") == .meetingStop)
        let mind = SuperMindController()
        mind.recordSummary("An earlier private answer")
        #expect(mind.resolveSavePayload(from: "Remember this project deadline")?.body == "project deadline")
        #expect(mind.resolveSavePayload(from: "Save that")?.body == "An earlier private answer")
        mind.resetCallTranscript()
        #expect(mind.resolveSavePayload(from: "Save that") == nil)
    }

    @Test func rejectsLookalikeMeetHosts() {
        #expect(MeetingNotetaker.extractMeetURL(from: "https://meet.google.com.evil.example/abc") == nil)
        #expect(MeetingNotetaker.extractMeetURL(from: "https://meet.google.com@example.org/abc") == nil)
        #expect(MeetingNotetaker.extractMeetURL(from: "http://meet.google.com/abc-defg-hij")?.scheme == "https")
    }
}
