import Foundation

/// 7-lane Smart Voice Router for Matry Live Call & Popover.
///
/// Decides whether an utterance should:
/// - `.answer`: answer directly out loud (NO browser tab, NO clicking, NO clutter).
/// - `.screenAnswer`: inspect ONE silent screenshot and answer out loud (NO clicking).
/// - `.build`: create a website/React app/project (checks installed coding IDEs first, then asks).
/// - `.buildFromScreen`: use the currently visible UI reference (e.g. Pinterest pin) to build/update the project.
/// - `.openPreview`: immediately open the live preview website in Safari.
/// - `.findReference`: open Pinterest with UI design inspiration matching the request.
/// - `.stopPreview`: stop any running localhost dev/preview server started by Matry.
/// - `.action`: hand off to the Mac-control agent (`SessionBrain`).
enum VoiceIntentLane: String, Equatable, Sendable {
    case answer
    case screenAnswer
    case build
    case buildEdit
    case buildUndo
    case buildStatus
    case workspaceInfo
    case mindSave
    case mindRecall
    case meetingStart
    case meetingStop
    case googleFiles
    case googleMeet
    case calendarRead
    case calendarCreate
    case mailRead
    case mailCompose
    case buildFromScreen
    case openPreview
    case findReference
    case stopPreview
    case action
}

extension VoiceIntentLane {
    var isConnector: Bool {
        [.calendarRead, .calendarCreate, .mailRead, .mailCompose, .googleFiles, .googleMeet].contains(self)
    }
}

enum VoiceIntentRouter {
    private static let calendarCreatePhrases: [String] = [
        "add to my calendar", "add to calendar", "add an event", "add event", "add a meeting",
        "add a call", "create a meeting", "create an event", "create event",
        "schedule a meeting", "schedule meeting", "schedule an event",
        "schedule a call", "put on my calendar", "add meeting", "book a meeting",
    ]

    private static let calendarReadPhrases: [String] = [
        "on my calendar", "my calendar", "upcoming event", "upcoming meeting",
        "any meetings", "next meeting", "next event", "my schedule", "what's my schedule",
        "check my calendar", "check calendar", "events today", "events tomorrow",
    ]

    private static let mailComposePhrases: [String] = [
        "draft an email", "draft email", "draft a mail", "send an email", "send email",
        "send a mail", "send mail to", "write an email", "compose an email", "compose email",
    ]

    private static let mailReadPhrases: [String] = [
        "check my gmail", "check gmail", "read my gmail", "my gmail",
        "check my email", "check my emails", "check email", "read my email", "read my emails",
        "unread email", "unread mail", "latest email", "recent email", "any new email",
        "check my inbox", "read my inbox",
    ]
    private static let meetingStopPhrases: [String] = [
        "stop meeting notes", "end meeting notes", "finish meeting notes",
        "stop taking notes", "meeting done", "meeting is over", "summarize the meeting",
    ]

    private static let meetingStartPhrases: [String] = [
        "start meeting notes", "take meeting notes", "take notes of this meeting",
        "take notes for this meeting", "record meeting notes", "join my meeting",
        "join the meeting", "come in my meeting", "transcribe this meeting",
        "transcribe my meeting", "meet.google.com/",
    ]

    private static let mindSavePhrases: [String] = [
        "remember this summary", "remember that summary", "save this summary", "save that summary",
        "remember this call", "save this call", "remember our conversation", "remember what we discussed",
        "remember about my business", "remember my business", "save to super mind",
        "save this note", "remember this", "save this", "keep that in mind", "save that",
        "remember what we just talked about",
    ]

    private static let mindRecallPhrases: [String] = [
        "what do you remember", "do you remember", "recall what", "what did we decide",
        "what did i tell you", "search my memory", "search super mind", "from your memory",
        "what do you know about my business",
    ]

    /// Questions asking which folder Matry can create, write, or edit files in.
    private static let workspaceInfoPhrases: [String] = [
        "which folder", "in which folder", "what folder", "where can you write",
        "where can you edit", "where do you save", "where are my projects",
        "can you write in", "can you make a folder", "can you create a folder",
        "permission to write", "permission to edit",
    ]
    /// Requests to stop a local website/preview server started by Matry.
    private static let stopPreviewPhrases: [String] = [
        "stop the website", "stop website", "stop preview", "stop the preview",
        "stop the server", "stop preview server", "stop local server",
        "shut down the website", "shut down the server", "close the preview server",
    ]

    /// Requests to undo the last change made to the active project.
    private static let buildUndoPhrases: [String] = [
        "undo the change", "undo last change", "undo that change", "revert the website",
        "revert last change", "roll back", "rollback", "go back to previous version",
    ]

    /// Questions checking what the live coding worker is currently doing.
    private static let buildStatusPhrases: [String] = [
        "what are you doing", "what is going on", "what's going on", "whats going on",
        "how is the build", "how's the build", "status of the website", "is the website ready",
        "are you still coding", "are you still building", "coding status", "build status",
    ]

    /// Requests to edit, fix, or debug an existing/active coding project.
    private static let buildEditPhrases: [String] = [
        "fix the error", "fix this error", "fix the errors", "fix that bug", "fix the bug",
        "showing error", "showing lots of error", "showing an error", "syntax error",
        "update the website", "edit the website", "change the website", "modify the website",
        "change the color", "change the theme", "add a section", "add a navbar", "add a footer",
        "add dark mode", "make it dark", "make it responsive", "improve the ui", "polish the ui",
        "fix the preview", "fix my website", "repair the website", "update my website",
    ]

    /// Requests to open/show the preview of the website Matry is building.
    private static let openPreviewPhrases: [String] = [
        "open the preview", "show me the preview", "show the preview", "preview website",
        "preview the website", "open the website you are making", "show me the website",
        "open my website", "show my website", "open the live preview", "show live preview",
        "open preview", "preview the site", "show the site",
    ]

    /// Requests to browse UI design inspiration / Pinterest reference UI.
    private static let findReferencePhrases: [String] = [
        "reference ui", "ui reference", "open pinterest", "search pinterest",
        "find on pinterest", "ui inspiration", "design inspiration", "find a ui",
        "find me a ui", "find a design", "find ui design", "look for ui",
    ]

    /// Requests to build using the UI currently shown on screen (e.g. selected Pinterest pin).
    private static let buildFromScreenPhrases: [String] = [
        "use this design", "use this ui", "build this ui", "build this design",
        "make something like this", "make a website like this", "copy this design",
        "clone this design", "match this ui", "match this design", "build like this",
    ]

    /// Requests asking Matry to build/create a website, React app, or coding project.
    private static let buildPhrases: [String] = [
        "make a website", "make me a website", "make one website", "make a one website",
        "build a website", "build me a website", "create a website", "create me a website",
        "code a website", "design a website", "website for me",
        "make a landing page", "build a landing page", "create a landing page",
        "make a portfolio", "build a portfolio", "create a portfolio",
        "make a web app", "build a web app", "create a web app",
        "make a react", "build a react", "create a react", "use react", "using react", "use the rack",
        "write the code directly", "make an app", "build an app", "create an app",
        "make me an app", "build me an app", "make a folder and add", "make a folder",
        "create a folder", "new folder", "add it in that", "create a file",
        "make a file", "write a file", "create a project",
        "build a project", "make a coding project", "write html", "create an html", "make an html",
    ]

    /// Action verbs/phrases that clearly ask Matry to operate the Mac.
    private static let explicitActionPhrases: [String] = [
        "open ", "launch ", "go to ", "navigate to ", "switch to ",
        "click ", "tap ", "press ", "double click", "right click",
        "scroll ", "swipe ", "drag ",
        "type ", "write ", "note down", "take a note", "add a note", "save to notes",
        "send a message", "send message", "send him", "send her", "message ", "reply to", "text ",
        "play ", "pause ", "resume ", "skip ", "next video", "previous video", "mute ", "unmute ", "volume ",
        "close ", "quit ", "minimize ", "maximize ", "fullscreen",
        "search on ", "search in ", "search safari", "search chrome", "search youtube", "search google",
        "find on ", "look up on ", "open a tab", "new tab", "new note",
        "create ", "delete ", "remove ", "download ", "install ", "copy ", "paste ",
        "cheapest flight", "book a ", "set a timer", "remind me",
    ]

    /// Deictic cues asking about what is currently visible on screen (read-only).
    private static let screenQuestionCues: [String] = [
        "on my screen", "on the screen", "on screen",
        "this page", "this screen", "this window", "this video", "this tab", "this app", "this error",
        "who is this", "what is this", "what's this", "whats this",
        "what does this", "what video is", "what song is", "what's playing", "whats playing",
        "summarize this", "summarise this", "explain this", "read this", "translate this",
        "what do you see", "can you see", "looking at",
    ]

    /// General-knowledge / conversational question starters.
    private static let questionStarters: [String] = [
        "where is ", "where does ", "where are ", "where was ", "where did ",
        "who is ", "who was ", "who are ", "who invented ", "who wrote ", "who directed ", "who won ", "who plays ",
        "what is ", "what's ", "whats ", "what are ", "what was ", "what were ", "what does ", "what do ", "what time ",
        "when is ", "when was ", "when did ", "when does ",
        "why is ", "why are ", "why does ", "why did ", "why do ",
        "how is ", "how are ", "how does ", "how did ", "how do ", "how many ", "how much ", "how old ", "how far ", "how long ", "how tall ",
        "which ", "whose ", "can you tell me ", "could you tell me ", "tell me about ", "tell me what ", "tell me who ", "tell me where ",
        "do you know ", "explain ", "define ", "meaning of ", "is it true ", "is there ",
        "calculate ", "convert ",
    ]

    static func route(_ raw: String) -> VoiceIntentLane {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .action }

        // Strip polite leading filler ("hey", "uh", "matry", "can you please")
        var lower = trimmed.lowercased()
        for prefix in ["hey matry", "hi matry", "ok matry", "okay matry", "matry,", "matry ", "marty,", "marty ", "uh ", "um ", "hey ", "actually "] {
            if lower.hasPrefix(prefix) {
                lower = String(lower.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        // Check Meeting Notetaker routes (Google Meet links & start/stop phrases).
        if meetingStopPhrases.contains(where: { lower.contains($0) }) {
            return .meetingStop
        }
        if meetingStartPhrases.contains(where: { lower.contains($0) }) {
            return .meetingStart
        }

        // Check Super Mind recall questions BEFORE save commands (so "what do you remember about my business?" never saves!).
        if mindRecallPhrases.contains(where: { lower.contains($0) }) {
            return .mindRecall
        }
        let isRecallQuestion = lower.hasPrefix("what ") || lower.hasPrefix("do you ") || lower.hasSuffix("?")
        let saveCommand = lower.hasPrefix("please ") ? String(lower.dropFirst(7)) : lower
        if !isRecallQuestion && mindSavePhrases.contains(where: {
            saveCommand == $0 || saveCommand.hasPrefix($0 + " ") || saveCommand.hasPrefix($0 + ":")
                || saveCommand == $0 + "."
        }) {
            return .mindSave
        }

        // Check workspace permission/folder info questions first.
        if workspaceInfoPhrases.contains(where: { lower.contains($0) }) {
            return .workspaceInfo
        }

        if lower.contains("google doc") || lower.contains("google drive") || lower.contains("drive pe") {
            return .googleFiles
        }
        if lower.contains("google meet") || lower.contains("meet link") || lower.contains("meet meeting") {
            return .googleMeet
        }
        if calendarCreatePhrases.contains(where: { lower.contains($0) }) ||
            lower.contains("meeting schedule") || lower.contains("meeting laga") ||
            (lower.contains("google calendar") && ["add ", "schedule ", "create "].contains(where: lower.contains)) {
            return .calendarCreate
        }
        if calendarReadPhrases.contains(where: { lower.contains($0) }) ||
            ["google calendar", "apple calendar", "my meetings", "what meetings", "my meeting", "reschedule", "cancel meeting", "availability", "am i free", "meri meeting", "aaj ki meeting"].contains(where: lower.contains) {
            return .calendarRead
        }
        if mailComposePhrases.contains(where: { lower.contains($0) }) ||
            ["reply to this email", "reply to the email", "send gmail", "compose gmail", "email bhej", "mail likh"].contains(where: lower.contains) {
            return .mailCompose
        }
        if mailReadPhrases.contains(where: { lower.contains($0) }) ||
            ["gmail", "important email", "search email", "summarize email", "apple mail", "email padho", "mail dikha"].contains(where: lower.contains) {
            return .mailRead
        }

        // Check stop-preview requests first.
        if stopPreviewPhrases.contains(where: { lower.contains($0) }) {
            return .stopPreview
        }

        // Check undo / revert requests.
        if lower == "undo" || buildUndoPhrases.contains(where: { lower.contains($0) }) {
            return .buildUndo
        }

        // Check live build status checks.
        if buildStatusPhrases.contains(where: { lower.contains($0) }) {
            return .buildStatus
        }

        // Check open-preview requests ("show me the preview website what you are making").
        if openPreviewPhrases.contains(where: { lower.contains($0) }) {
            return .openPreview
        }

        // Check UI reference / Pinterest inspiration requests.
        if findReferencePhrases.contains(where: { lower.contains($0) }) {
            return .findReference
        }

        // Check build-from-selected-screen-reference requests ("use this design").
        if buildFromScreenPhrases.contains(where: { lower.contains($0) }) {
            return .buildFromScreen
        }

        // Check edit/fix requests on the active project.
        if buildEditPhrases.contains(where: { lower.contains($0) }) {
            return .buildEdit
        }

        // Check coding/website/React builder requests (guard against casual talk or "how do I...").
        let isCasualTalk = lower.hasPrefix("remind ") || lower.hasPrefix("i think ")
            || lower.contains("let's talk") || lower.contains("hold off")
            || (lower.contains("previous") && !lower.contains("build "))
        let isHowToQuestion = questionStarters.contains(where: { lower.hasPrefix($0) })
            && !lower.hasPrefix("can you ") && !lower.hasPrefix("could you ")
        if !isHowToQuestion && !isCasualTalk && buildPhrases.contains(where: { lower.contains($0) }) {
            return .build
        }

        // Check screen-only read questions first ("who is this on my screen?", "summarize this page").
        if screenQuestionCues.contains(where: { lower.contains($0) })
            && !explicitActionPhrases.contains(where: { lower.hasPrefix($0) || lower.contains(" and \($0)") }) {
            return .screenAnswer
        }

        // Explicit UI/app actions always go to the computer-control agent.
        if explicitActionPhrases.contains(where: { lower.contains($0) }) {
            // Guard: "tell me what X means" / "what is the open time" shouldn't misfire unless verb is actionable.
            let isPureQuestion = questionStarters.contains(where: { lower.hasPrefix($0) })
                && !["open ", "click ", "scroll ", "play ", "pause ", "skip ", "type ", "write ", "note down", "send ", "search on ", "search in ", "search safari", "search youtube", "go to ", "close ", "new tab", "new note"].contains(where: { lower.contains($0) })
            if !isPureQuestion {
                return .action
            }
        }

        // Default to warm conversation (.answer) so feelings, stories, opinions,
        // and casual chat never trigger the Mac-clicking robot ("Okay, on it").
        return .answer
    }
}
