import AppKit
import FreefallClient
import Foundation

/// Safe macOS Mail / Gmail connector.
///
/// Works immediately with any Gmail, iCloud, or Outlook account connected in
/// macOS Mail (zero Google Cloud OAuth secret needed in a public DMG).
/// Supports reading recent/unread messages, creating drafts, and sending ONLY
/// after explicit user confirmation on the draft card.
final class MailConnector: ObservableObject, @unchecked Sendable {
    static let shared = MailConnector()

    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: "matry.connector.mail.enabled") }
    }
    @Published var allowSend: Bool {
        didSet { UserDefaults.standard.set(allowSend, forKey: "matry.connector.mail.allowSend") }
    }
    private var draftHold: UUID?
    @Published var pendingDraft: PendingEmailDraft? {
        didSet {
            if pendingDraft != nil, draftHold == nil { draftHold = ConnectorPrivacy.begin() }
            if pendingDraft == nil, let draftHold {
                ConnectorPrivacy.end(draftHold)
                self.draftHold = nil
            }
        }
    }
    @Published var statusMessage = "Ready (uses macOS Mail / synced Gmail)"
    @Published var lastMessages: [EmailSummary] = []

    struct EmailSummary: Identifiable, Equatable {
        let id = UUID()
        let sender: String
        let subject: String
        let date: String
        let unread: Bool
    }

    struct PendingEmailDraft: Identifiable, Equatable {
        let id = UUID()
        var to: String
        var subject: String
        var body: String
    }

    init() {
        isEnabled = UserDefaults.standard.object(forKey: "matry.connector.mail.enabled") as? Bool ?? false
        allowSend = UserDefaults.standard.object(forKey: "matry.connector.mail.allowSend") as? Bool ?? false
    }

    func fetchRecent(unreadOnly: Bool = false, limit: Int = 5, completion: @escaping (String) -> Void) {
        guard isEnabled else {
            completion("Mail/Gmail connector is turned off. Enable it in Settings → Connectors.")
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let filter = unreadOnly ? "whose read status is false" : ""
            let script = """
            tell application "Mail"
                set msgs to (messages of inbox \(filter))
                set total to count of msgs
                if total is 0 then return ""
                set maxCount to \(max(1, min(10, limit)))
                if total < maxCount then set maxCount to total
                set out to ""
                repeat with i from 1 to maxCount
                    set m to item i of msgs
                    set s to subject of m
                    set f to sender of m
                    set d to (date received of m) as string
                    set u to (read status of m) as string
                    set out to out & f & "|||" & s & "|||" & d & "|||" & u & "\\n"
                end repeat
                return out
            end tell
            """
            let result = self.runAppleScript(script)
            DispatchQueue.main.async {
                if let err = result.error {
                    self.statusMessage = "Couldn't read Mail: \(err)"
                    completion("I couldn't read Mail right now. Make sure Gmail/Mail is set up in macOS Mail and Automation permission is allowed.")
                    return
                }
                let lines = result.output.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
                var parsed: [EmailSummary] = []
                for line in lines {
                    let parts = line.components(separatedBy: "|||")
                    guard parts.count >= 4 else { continue }
                    let readStatus = parts[3].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    parsed.append(EmailSummary(
                        sender: parts[0].trimmingCharacters(in: .whitespacesAndNewlines),
                        subject: parts[1].trimmingCharacters(in: .whitespacesAndNewlines),
                        date: parts[2].trimmingCharacters(in: .whitespacesAndNewlines),
                        unread: readStatus == "false"
                    ))
                }
                self.lastMessages = parsed
                if parsed.isEmpty {
                    let msg = unreadOnly ? "You have no unread emails." : "Your inbox is empty."
                    self.statusMessage = msg
                    completion(msg)
                } else {
                    self.statusMessage = "Connected · \(parsed.count) recent email\(parsed.count == 1 ? "" : "s")"
                    let bullets = parsed.prefix(5).map { e in
                        let mark = e.unread ? "• [Unread] " : "• "
                        return "\(mark)\(e.subject) — \(e.sender)"
                    }
                    let heading = unreadOnly ? "Unread emails:" : "Latest emails:"
                    completion(heading + "\n" + bullets.joined(separator: "\n"))
                }
            }
        }
    }

    func saveDraftInMail(_ draft: PendingEmailDraft, completion: @escaping (Bool, String) -> Void) {
        guard isEnabled else {
            completion(false, "Mail/Gmail connector is disabled in Settings → Connectors.")
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let toEsc = Self.escape(draft.to)
            let subjEsc = Self.escape(draft.subject)
            let bodyEsc = Self.escape(draft.body)
            let script = """
            tell application "Mail"
                set newMsg to make new outgoing message with properties {subject:"\(subjEsc)", content:"\(bodyEsc)", visible:true}
                tell newMsg
                    if "\(toEsc)" is not "" then
                        make new to recipient at end of to recipients with properties {address:"\(toEsc)"}
                    end if
                end tell
                activate
            end tell
            """
            let res = self.runAppleScript(script)
            DispatchQueue.main.async {
                if let err = res.error {
                    completion(false, "Couldn't create draft: \(err)")
                } else {
                    self.pendingDraft = nil
                    completion(true, "Opened your email draft in Mail so you can review and send.")
                }
            }
        }
    }

    func sendApprovedDraft(_ draft: PendingEmailDraft, completion: @escaping (Bool, String) -> Void) {
        guard isEnabled else {
            completion(false, "Mail/Gmail connector is disabled.")
            return
        }
        guard allowSend else {
            completion(false, "Sending emails is turned off in Settings → Connectors. I can save it as a draft instead.")
            return
        }
        guard !draft.to.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            completion(false, "Please enter a recipient email address first.")
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let toEsc = Self.escape(draft.to)
            let subjEsc = Self.escape(draft.subject)
            let bodyEsc = Self.escape(draft.body)
            let script = """
            tell application "Mail"
                set newMsg to make new outgoing message with properties {subject:"\(subjEsc)", content:"\(bodyEsc)", visible:false}
                tell newMsg
                    make new to recipient at end of to recipients with properties {address:"\(toEsc)"}
                end tell
                send newMsg
            end tell
            """
            let res = self.runAppleScript(script)
            DispatchQueue.main.async {
                if let err = res.error {
                    completion(false, "Couldn't send email: \(err)")
                } else {
                    self.pendingDraft = nil
                    completion(true, "Sent email to \(draft.to).")
                }
            }
        }
    }

    static func parseComposeRequest(_ raw: String) -> PendingEmailDraft {
        var to = ""
        if let rx = try? NSRegularExpression(pattern: #"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, options: [.caseInsensitive]) {
            let ns = raw as NSString
            if let m = rx.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) {
                to = ns.substring(with: m.range)
            }
        }
        var body = raw
        if let r = raw.range(of: "saying ", options: .caseInsensitive) {
            body = String(raw[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let r = raw.range(of: "that ", options: .caseInsensitive) {
            body = String(raw[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let subject = body.split(separator: " ").prefix(6).joined(separator: " ")
        return PendingEmailDraft(
            to: to,
            subject: subject.isEmpty ? "Message from Matry" : String(subject),
            body: body
        )
    }

    func openMailAccounts() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private func runAppleScript(_ source: String) -> (output: String, error: String?) {
        var errorDict: NSDictionary?
        guard let script = NSAppleScript(source: source) else {
            return ("", "Invalid script")
        }
        let desc = script.executeAndReturnError(&errorDict)
        if let errorDict {
            let msg = errorDict[NSAppleScript.errorMessage] as? String ?? "Automation permission needed"
            return ("", msg)
        }
        return (desc.stringValue ?? "", nil)
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: " ")
    }
}
