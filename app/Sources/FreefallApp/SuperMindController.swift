import Foundation
import FreefallCore

/// Manages Matry's local **Super Mind** state, rolling Live Call transcript,
/// and last-summary capture so saying *"remember this summary"* saves the
/// actual full summary or conversation (never a truncated 200-char stub).
final class SuperMindController: ObservableObject, @unchecked Sendable {
    static let shared = SuperMindController()

    @Published var entries: [SuperMindItem] = []
    @Published var totalCount = 0
    @Published var statusNote: String?

    /// Rolling summary/answer text captured whenever Matry finishes a task or answers.
    private(set) var lastSummaryText = ""
    /// Rolling turn buffer for the current Live Call (capped at 24 turns).
    private(set) var callTranscript: [String] = []
    private let maxTurns = 24

    func recordSummary(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 12 else { return }
        lastSummaryText = String(clean.prefix(12_000))
    }

    func recordCallTurn(role: String, text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 3 else { return }
        callTranscript.append("\(role): \(clean)")
        if callTranscript.count > maxTurns {
            callTranscript.removeFirst(callTranscript.count - maxTurns)
        }
    }

    func resetCallTranscript() {
        lastSummaryText = ""
        callTranscript.removeAll()
    }

    /// Resolves natural save phrases like *"remember this summary"*,
    /// *"save this call"*, or *"remember about my business: ..."*.
    func resolveSavePayload(from raw: String) -> (category: String, title: String, body: String, pinned: Bool)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        // 1. Save rolling call transcript
        if lower.contains("this call") || lower.contains("our conversation") || lower.contains("what we discussed") || lower.contains("we just talked") {
            let text = callTranscript.joined(separator: "\n")
            guard !text.isEmpty else { return nil }
            let df = DateFormatter(); df.dateFormat = "d MMM, h:mm a"
            return ("summary", "Call summary (\(df.string(from: Date())))", text, false)
        }

        // 2. Save last summary / answer ("remember this summary", "save that")
        var command = lower.trimmingCharacters(in: .punctuationCharacters)
        for prefix in ["hey matry ", "hi matry ", "matry ", "please "] where command.hasPrefix(prefix) {
            command.removeFirst(prefix.count)
        }
        if ["remember this summary", "remember that summary", "save this summary", "save that summary",
            "remember this", "save this", "remember that", "save that", "keep that in mind"].contains(command) {
            guard !lastSummaryText.isEmpty else { return nil }
            let first = lastSummaryText.components(separatedBy: .newlines).first ?? "Saved summary"
            let title = String(first.prefix(64))
            return ("summary", title, lastSummaryText, false)
        }

        // 3. Explicit business / project / decision / fact note
        var body = trimmed
        for prefix in [
            "hey matry ", "hi matry ", "matry ", "please ",
            "remember about my business ", "remember my business ",
            "remember this ", "remember that ", "save to super mind ",
            "remember: ", "remember ", "save this note ",
        ] {
            if body.lowercased().hasPrefix(prefix) {
                body = String(body.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        guard body.count >= 4 else { return nil }

        let category: String
        let pinned: Bool
        if lower.contains("business") || lower.contains("company") || lower.contains("brand") || lower.contains("startup") || lower.contains("client") {
            category = "business"
            pinned = true
        } else if lower.contains("project") || lower.contains("website") || lower.contains("product") || lower.contains("app") {
            category = "project"
            pinned = false
        } else if lower.contains("decided") || lower.contains("decision") {
            category = "decision"
            pinned = false
        } else if lower.contains("summary") {
            category = "summary"
            pinned = false
        } else {
            category = "fact"
            pinned = false
        }
        return (category, "", body, pinned)
    }

    static let categories: [(id: String, label: String)] = [
        ("", "All"),
        ("business", "Business"),
        ("project", "Projects"),
        ("summary", "Summaries"),
        ("decision", "Decisions"),
        ("person", "People"),
        ("fact", "Facts"),
        ("preference", "Prefs"),
    ]
}
