import Foundation
import FreefallCore

typealias GoogleJSON = [String: Any]

struct GoogleFile: Equatable {
    let name: String
    let bytes: Data
    init(_ url: URL) throws {
        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
              (attributes.fileSize ?? Int.max) <= 12_000_000, GoogleValidation.header(url.lastPathComponent) else { throw GoogleError.invalid }
        name = url.lastPathComponent
        let lower = name.lowercased()
        guard !lower.hasPrefix(".env"), !lower.hasPrefix("client_secret"),
              !["credentials.json", "token.json", "tokens.json", "auth.json", "id_rsa", "id_ed25519"].contains(lower),
              !["key", "p8", "pem", "p12", "pfx", "keychain-db"].contains(url.pathExtension.lowercased())
        else { throw GoogleError.sensitiveFile }
        bytes = try Data(contentsOf: url)
        guard bytes.count <= 12_000_000 else { throw GoogleError.invalid }
        if let text = String(data: bytes, encoding: .utf8),
           text.range(of: #"(?i)-----BEGIN [A-Z ]*PRIVATE KEY-----|"(?:client_secret|private_key|refresh_token|access_token)"\s*:\s*"[^"]+"|GOCSPX-[a-z0-9_-]{12,}"#, options: .regularExpression) != nil {
            throw GoogleError.sensitiveFile
        }
    }
}

enum GoogleValidation {
    static func header(_ text: String) -> Bool {
        text.utf8.count <= 900 && text.rangeOfCharacter(from: .controlCharacters) == nil &&
            text.rangeOfCharacter(from: .newlines) == nil
    }
    static func addresses(_ input: String) throws -> [String] {
        if input.isEmpty { return [] }
        guard header(input) else { throw GoogleError.invalid }
        let list = input.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        for email in list {
            guard email.count <= 254, !email.contains(".."), !email.contains(".@"),
                  email.prefix(while: { $0 != "@" }).count <= 64,
                  email.range(of: #"^[a-zA-Z0-9_%+-][a-zA-Z0-9._%+-]*@(?:[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,63}\z"#,
                              options: .regularExpression) != nil else { throw GoogleError.invalid }
        }
        return list
    }
    static func id(_ value: String) throws -> String {
        guard value.range(of: #"^[A-Za-z0-9_-]{1,1024}\z"#, options: .regularExpression) != nil else { throw GoogleError.invalid }
        return value
    }
    static func meeting(_ uri: String?) -> URL? {
        guard let uri, uri.range(of: #"^https://meet\.google\.com/[a-z]{3}-[a-z]{4}-[a-z]{3}\z"#, options: .regularExpression) != nil else { return nil }
        return URL(string: uri)
    }
}

struct GoogleMail: Equatable {
    var to = "", cc = "", bcc = "", subject = "", body = ""
    var thread: String?
    var replyID: String?
    var attachment: GoogleFile?
    var saveDraft = false

    func validate() throws {
        let list = try GoogleValidation.addresses(to)
        _ = try GoogleValidation.addresses(cc)
        _ = try GoogleValidation.addresses(bcc)
        guard !list.isEmpty, GoogleValidation.header(subject), body.utf8.count <= 1_000_000,
              !body.isEmpty, (thread == nil) == (replyID == nil) else { throw GoogleError.invalid }
        if let replyID {
            guard GoogleValidation.header(replyID),
                  replyID.range(of: #"^<[^<>\s]+@[^<>\s]+>\z"#, options: .regularExpression) != nil else { throw GoogleError.invalid }
        }
    }

    /// Use the shipped CPython email library in isolated mode. Only the reviewed
    /// fields enter stdin. No shell, temporary file, brain process or model.
    func mime(from: String, python: String) throws -> Data {
        try validate()
        guard try GoogleValidation.addresses(from).count == 1 else { throw GoogleError.invalid }
        var fields = ["From": from, "To": to, "Cc": cc, "Bcc": bcc, "Subject": subject]
        if let replyID { fields["In-Reply-To"] = replyID; fields["References"] = replyID }
        var input: GoogleJSON = ["headers": fields, "text": body]
        if let file = attachment {
            input["file"] = file.name
            input["bytes"] = file.bytes.base64EncodedString()
        }
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = ["-I", "-B", "-S", "-c", """
        import sys,json,base64
        from email.message import EmailMessage
        from email.policy import SMTP
        data=json.load(sys.stdin.buffer)
        msg=EmailMessage(policy=SMTP)
        for name,value in data['headers'].items():
            if value: msg[name]=value
        msg.set_content(data['text'], charset='utf-8', cte='base64')
        if 'file' in data:
            msg.add_attachment(base64.b64decode(data['bytes']), maintype='application',
                               subtype='octet-stream', filename=data['file'])
        sys.stdout.buffer.write(msg.as_bytes())
        """]
        process.environment = [:]
        process.standardError = FileHandle.nullDevice
        process.standardInput = stdin
        process.standardOutput = stdout
        let data = try JSONSerialization.data(withJSONObject: input)
        try process.run()
        try stdin.fileHandleForWriting.write(contentsOf: data)
        try stdin.fileHandleForWriting.close()
        let result = try stdout.fileHandleForReading.readToEnd()
        process.waitUntilExit()
        guard process.terminationStatus == 0, let result, !result.isEmpty else { throw GoogleError.invalid }
        return result
    }
}

struct GoogleCalendar: Equatable {
    var id = "primary"
    var name = "Primary"
    var path: String {
        id.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))) ?? ""
    }
}

struct GoogleEvent: Equatable {
    enum Change: String { case create = "Create event", update = "Update event", cancel = "Cancel event" }
    var change = Change.create
    var calendar = GoogleCalendar()
    var id = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
    var etag = ""
    var title = "", attendees = "", location = "", notes = ""
    var start = Date(), end = Date().addingTimeInterval(1800)
    var zone = TimeZone.current.identifier
    var notify = true
    var addMeet = false
    var existingMeet: URL?
    var frequency = ""
    var count = 5
    var reminder = -1
    var conferenceID = UUID().uuidString
    var needsAttendee = false
    var originalAttendees: [GoogleJSON] = []
    var originalGuests = ""

    static func == (lhs: Self, rhs: Self) -> Bool {
        // The wire payload includes the original guest metadata preserved on patch.
        guard let a = try? lhs.payload(), let b = try? rhs.payload() else { return false }
        return lhs.id == rhs.id && lhs.change == rhs.change && lhs.calendar == rhs.calendar &&
            lhs.etag == rhs.etag && lhs.notify == rhs.notify && NSDictionary(dictionary: a).isEqual(to: b)
    }

    func payload() throws -> GoogleJSON {
        _ = try GoogleValidation.id(id)
        guard calendar.id != ".", calendar.id != "..", !calendar.path.isEmpty,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, end > start,
              TimeZone(identifier: zone) != nil, GoogleValidation.header(title),
              change == .create || (!etag.isEmpty && GoogleValidation.header(etag)) else { throw GoogleError.invalid }
        if change == .cancel { return [:] }
        let guests = try GoogleValidation.addresses(attendees)
        guard !needsAttendee || !guests.isEmpty else { throw GoogleError.invalid }
        let iso = ISO8601DateFormatter()
        func date(_ value: Date) -> GoogleJSON { ["dateTime": iso.string(from: value), "timeZone": zone] }
        var data: GoogleJSON = ["summary": title, "start": date(start), "end": date(end),
                                "description": notes, "location": location]
        if change == .create { data["id"] = id }
        if change == .create || attendees != originalGuests {
            data["attendees"] = guests.map { email in
                originalAttendees.first { $0["email"] as? String == email } ?? ["email": email]
            }
        }
        if reminder >= 0 {
            guard reminder <= 40320 else { throw GoogleError.invalid }
            data["reminders"] = ["useDefault": false, "overrides": [["method": "popup", "minutes": reminder]]]
        }
        if !frequency.isEmpty {
            guard change == .create, ["DAILY","WEEKLY","MONTHLY","YEARLY"].contains(frequency),
                  (2...100).contains(count) else { throw GoogleError.invalid }
            data["recurrence"] = ["RRULE:FREQ=\(frequency);COUNT=\(count)"]
        }
        if addMeet {
            data["conferenceData"] = ["createRequest": ["requestId": conferenceID,
                "conferenceSolutionKey": ["type": "hangoutsMeet"]]] as GoogleJSON
        }
        return data
    }
}

struct GoogleDocument: Equatable {
    var title = "", text = ""
    var id: String?
    var revision: String?
}

enum GoogleAction: Equatable {
    case email(GoogleMail)
    case event(GoogleEvent)
    case instant
    case document(GoogleDocument)
    case upload(GoogleFile)

    var permissions: Set<GooglePermission> {
        switch self {
        case .email(let m): return [m.saveDraft ? .draft : .send]
        case .event(let e):
            var needed: Set<GooglePermission> = [e.addMeet ? .scheduled : .write]
            if e.calendar.id != "primary" { needed.insert(.calendars) }
            return needed
        case .instant: return [.instant]
        case .document: return [.edit]
        case .upload: return [.upload]
        }
    }
    var title: String {
        switch self {
        case .email(let m): return m.saveDraft ? "Save Gmail draft" : "Approve and Send"
        case .event(let e):
            if e.change == .cancel { return "Confirm cancellation" }
            if !e.attendees.isEmpty && e.notify { return e.change == .create ? "Confirm & Invite" : "Confirm & Notify" }
            return e.change.rawValue
        case .instant: return "Create instant Google Meet"
        case .document(let d): return d.id == nil ? "Create Google Doc" : "Append to Google Doc"
        case .upload: return "Upload to My Drive"
        }
    }
    func validate() throws {
        switch self {
        case .email(let m): try m.validate()
        case .event(let e): _ = try e.payload()
        case .document(let d):
            guard !d.title.isEmpty, d.text.utf8.count <= 1_000_000 else { throw GoogleError.invalid }
            if let id = d.id {
                _ = try GoogleValidation.id(id)
                guard !d.text.isEmpty, d.revision?.isEmpty == false else { throw GoogleError.invalid }
            }
        default: break
        }
    }
}
