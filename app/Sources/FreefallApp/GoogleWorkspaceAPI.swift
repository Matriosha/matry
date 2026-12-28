import Foundation
import FreefallCore
import NaturalLanguage

struct WorkspaceItem: Identifiable {
    let id = UUID()
    var title: String
    var detail = ""
    var link: URL?
    var thread: String?
    var reply: GoogleMail?
    var event: GoogleEvent?
    var document: GoogleDocument?
    var fileID: String?
    var calendar: GoogleCalendar?
}

enum WorkspaceQuery {
    case inbox(String, Int)
    case thread(String)
    case calendar(GoogleCalendar, Date, Date, String, Bool)
    case calendars
    case availability(Date, Date)
    case files(Bool, String)
    case document(String)
}

/// Local extractive summary. Never run returned text through the command router.
enum WorkspaceText {
    static func summary(_ text: String) -> String {
        let tokenizer = NLTokenizer(unit: .sentence)
        let source = String(text.prefix(80_000))
        tokenizer.string = source
        var sentences = [String]()
        tokenizer.enumerateTokens(in: source.startIndex..<source.endIndex) { range, _ in
            sentences.append(String(source[range]).trimmingCharacters(in: .whitespacesAndNewlines))
            return sentences.count < 3
        }
        return String(sentences.joined(separator: " ").prefix(750))
    }

    static func plain(_ payload: GoogleJSON) -> String {
        if payload["mimeType"] as? String == "text/plain", (payload["filename"] as? String ?? "").isEmpty,
           let body = payload["body"] as? GoogleJSON, var encoded = body["data"] as? String {
            encoded = encoded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
            if let data = Data(base64Encoded: encoded) { return String(decoding: data, as: UTF8.self) }
        }
        return (payload["parts"] as? [GoogleJSON] ?? []).map(plain).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

@MainActor
struct GoogleWorkspaceAPI {
    let google: GoogleOAuthConnector
    let ticket: UUID
    private let gmail = "https://gmail.googleapis.com/gmail/v1/users/me/"
    private let calendar = "https://www.googleapis.com/calendar/v3/"
    private let docs = "https://docs.googleapis.com/v1/documents"

    private var testPython: String?

    init(_ google: GoogleOAuthConnector) {
        self.google = google
        self.ticket = google.generation
    }

    #if DEBUG
    init(testing google: GoogleOAuthConnector, python: String) {
        self.init(google)
        self.testPython = python
    }
    #endif

    private func call(_ path: String, _ permissions: Set<GooglePermission>, query: [String: String] = [:],
                      method: String = "GET", json: GoogleJSON? = nil, etag: String? = nil,
                      upload: (Data, String)? = nil) async throws -> GoogleJSON {
        guard var components = URLComponents(string: path) else { throw GoogleError.invalid }
        if !query.isEmpty {
            components.queryItems = query.map(URLQueryItem.init)
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else { throw GoogleError.invalid }
        var req = URLRequest(url: url)
        req.httpMethod = method
        if let etag { req.setValue(etag, forHTTPHeaderField: "If-Match") }
        if let json {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        if let (bytes, type) = upload {
            req.httpBody = bytes
            req.setValue(type, forHTTPHeaderField: "Content-Type")
        }
        return try await google.perform(req, requiring: permissions, ticket: ticket)
    }

    func read(_ query: WorkspaceQuery) async throws -> [WorkspaceItem] {
        switch query {
        case .inbox(let search, let limit):
            let result = try await call(gmail + "messages", [.mailRead],
                                        query: ["q": search, "maxResults": String(max(1, min(20, limit)))])
            var rows = [WorkspaceItem]()
            for entry in result["messages"] as? [GoogleJSON] ?? [] {
                let id = try GoogleValidation.id(entry["id"] as? String ?? "")
                let mail = try await call(gmail + "messages/" + id, [.mailRead],
                    query: ["format": "metadata", "fields": "threadId,snippet,payload/headers"])
                rows.append(Self.message(mail))
            }
            return rows
        case .thread(let id):
            let result = try await call(gmail + "threads/" + GoogleValidation.id(id), [.mailRead], query: ["format": "full"])
            return (result["messages"] as? [GoogleJSON] ?? []).map(Self.message)
        case let .availability(start, end):
            guard end > start, end.timeIntervalSince(start) <= 86_400 else { throw GoogleError.invalid }
            let iso = ISO8601DateFormatter()
            let result = try await call(calendar + "calendars/primary/events", [.events], query: [
                "timeMin": iso.string(from: start), "timeMax": iso.string(from: end),
                "singleEvents": "true", "fields": "items(status,transparency),nextPageToken"
            ])
            guard let list = result["items"] as? [GoogleJSON] else { throw GoogleError.response }
            let busy = list.contains { $0["status"] as? String != "cancelled" && $0["transparency"] as? String != "transparent" }
            let title = busy ? "Busy on your primary calendar" :
                result["nextPageToken"] != nil ? "Availability unconfirmed" : "No blocking events on your primary calendar"
            return [WorkspaceItem(title: title, detail: start.formatted() + " – " + end.formatted() + " · " + TimeZone.current.identifier)]
        case .calendars:
            let result = try await call(calendar + "users/me/calendarList", [.calendars],
                                        query: ["minAccessRole": "owner", "fields": "items(id,summary)"])
            return (result["items"] as? [GoogleJSON] ?? []).compactMap {
                guard let id = $0["id"] as? String, let title = $0["summary"] as? String else { return nil }
                return WorkspaceItem(title: title, detail: id, calendar: GoogleCalendar(id: id, name: title))
            }
        case let .calendar(source, start, end, search, meetings):
            var permissions: Set<GooglePermission> = [.events]
            if source.id != "primary" { permissions.insert(.calendars) }
            let iso = ISO8601DateFormatter()
            var params = ["timeMin": iso.string(from: start), "timeMax": iso.string(from: end),
                          "singleEvents": "true", "orderBy": "startTime", "maxResults": "100"]
            if !search.isEmpty { params["q"] = search }
            let result = try await call(calendar + "calendars/" + source.path + "/events", permissions, query: params)
            var rows = (result["items"] as? [GoogleJSON] ?? []).map { Self.event($0, source) }
            if meetings { rows = rows.filter { $0.link != nil } }
            if result["nextPageToken"] != nil { rows.append(WorkspaceItem(title: "More events available. Narrow the date range.")) }
            return rows
        case let .files(documents, search):
            var filter = "trashed = false"
            if documents { filter += " and mimeType = 'application/vnd.google-apps.document'" }
            if !search.isEmpty {
                let safe = search.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
                filter += " and name contains '\(safe)'"
            }
            let result = try await call("https://www.googleapis.com/drive/v3/files", [documents ? .documents : .files],
                query: ["q": filter, "fields": "files(id,name,mimeType)", "pageSize": "50", "orderBy": "modifiedTime desc"])
            return (result["files"] as? [GoogleJSON] ?? []).compactMap {
                guard let id = try? GoogleValidation.id($0["id"] as? String ?? "") else { return nil }
                let doc = $0["mimeType"] as? String == "application/vnd.google-apps.document"
                return WorkspaceItem(title: $0["name"] as? String ?? "Untitled",
                    link: URL(string: "https://drive.google.com/open?id=" + id), fileID: doc ? id : nil)
            }
        case .document(let id):
            let result = try await call(docs + "/" + GoogleValidation.id(id), [.documents])
            let title = result["title"] as? String ?? "Document"
            let parts = (result["body"] as? GoogleJSON)?["content"] as? [GoogleJSON] ?? []
            let paragraphs = parts.compactMap { ($0["paragraph"] as? GoogleJSON)?["elements"] as? [GoogleJSON] }
            let text = paragraphs.flatMap { $0 }.compactMap { ($0["textRun"] as? GoogleJSON)?["content"] as? String }.joined()
            return [WorkspaceItem(title: title, detail: text, document: GoogleDocument(title: title, id: id, revision: result["revisionId"] as? String))]
        }
    }

    static func message(_ mail: GoogleJSON) -> WorkspaceItem {
        let payload = mail["payload"] as? GoogleJSON ?? [:]
        let headers = payload["headers"] as? [[String: String]] ?? []
        func header(_ name: String) -> String {
            headers.first { $0["name"]?.lowercased() == name }?["value"] ?? ""
        }
        let thread = mail["threadId"] as? String
        let subject = header("subject")
        let text = WorkspaceText.plain(payload)
        var item = WorkspaceItem(title: subject.isEmpty ? "(No subject)" : subject,
            detail: header("from") + "\n" + (text.isEmpty ? mail["snippet"] as? String ?? "" : text), thread: thread)
        let recipient = header("reply-to").isEmpty ? header("from") : header("reply-to")
        let address = recipient.replacingOccurrences(of: #"^[^<>]*<([^<>]+)>$"#, with: "$1", options: .regularExpression)
        if thread != nil && !header("message-id").isEmpty {
            item.reply = GoogleMail(to: (try? GoogleValidation.addresses(address))?.count == 1 ? address : "",
                subject: subject.lowercased().hasPrefix("re:") ? subject : "Re: " + subject,
                thread: thread, replyID: header("message-id"), saveDraft: true)
        }
        return item
    }

    static func event(_ json: GoogleJSON, _ calendar: GoogleCalendar) -> WorkspaceItem {
        let title = json["summary"] as? String ?? "Untitled event"
        let start = json["start"] as? GoogleJSON ?? [:]
        let end = json["end"] as? GoogleJSON ?? [:]
        let link = GoogleValidation.meeting(json["hangoutLink"] as? String)
        var item = WorkspaceItem(title: title, detail: start["date"] as? String ?? "", link: link)
        let iso = ISO8601DateFormatter()
        guard let a = iso.date(from: start["dateTime"] as? String ?? ""),
              let b = iso.date(from: end["dateTime"] as? String ?? "") else { return item }
        item.detail = a.formatted() + " – " + b.formatted() + " · " + TimeZone.current.identifier
        guard let id = json["id"] as? String, let etag = json["etag"] as? String,
              json["attendeesOmitted"] as? Bool != true, json["locked"] as? Bool != true else { return item }
        var e = GoogleEvent(change: .update, calendar: calendar, id: id, etag: etag, title: title)
        e.start = a; e.end = b
        e.zone = start["timeZone"] as? String ?? TimeZone.current.identifier
        e.originalAttendees = json["attendees"] as? [GoogleJSON] ?? []
        e.attendees = e.originalAttendees.compactMap { $0["email"] as? String }.joined(separator: ", ")
        e.originalGuests = e.attendees
        e.location = json["location"] as? String ?? ""
        e.notes = json["description"] as? String ?? ""
        e.existingMeet = link
        item.event = e
        return item
    }

    func submit(_ approval: WorkspaceApproval) async throws -> WorkspaceItem {
        let action = try approval.consume(ticket: ticket)
        try google.check(ticket)
        try action.validate()
        let required = action.permissions
        guard required.isSubset(of: google.granted) else { throw GoogleError.permission }
        do {
            switch action {
            case .email(let message):
                let from = google.connectedEmail
                let python = try testPython ?? BrainLaunch.pythonCommand([], install: nil, bundlePath: Bundle.main.bundlePath,
                    uvCandidates: [], exists: FileManager.default.fileExists(atPath:)).executable
                let mime = try await Task.detached { try message.mime(from: from, python: python) }.value
                var body: GoogleJSON = ["raw": mime.googleBase64]
                if let thread = message.thread { body["threadId"] = try GoogleValidation.id(thread) }
                let result = try await call(gmail + (message.saveDraft ? "drafts" : "messages/send"), required,
                    method: "POST", json: message.saveDraft ? ["message": body] : body)
                guard result["id"] is String else { throw GoogleError.unknown }
                return WorkspaceItem(title: message.saveDraft ? "Gmail draft saved." : "Gmail confirmed the message was sent.")
            case .event(let e): return try await change(e, required)
            case .instant:
                let result = try await call("https://meet.googleapis.com/v2/spaces", required, method: "POST", json: [:])
                guard let link = GoogleValidation.meeting(result["meetingUri"] as? String) else { throw GoogleError.unknown }
                return WorkspaceItem(title: "Your Meet link is ready.", link: link)
            case .document(let d):
                let id: String
                if let existing = d.id { id = existing }
                else {
                    let result = try await call(docs, required, method: "POST", json: ["title": d.title])
                    id = try GoogleValidation.id(result["documentId"] as? String ?? "")
                }
                let link = URL(string: "https://docs.google.com/document/d/\(id)/edit")
                if !d.text.isEmpty {
                    let insert: GoogleJSON = ["text": d.text, "endOfSegmentLocation": GoogleJSON()]
                    var data: GoogleJSON = ["requests": [["insertText": insert]]]
                    if let revision = d.revision { data["writeControl"] = ["requiredRevisionId": revision] }
                    do {
                        _ = try await call(docs + "/" + id + ":batchUpdate", required, method: "POST", json: data)
                    } catch {
                        try google.check(ticket)
                        return WorkspaceItem(title: "Document exists. Check it before retrying the text change.", link: link)
                    }
                }
                return WorkspaceItem(title: "Document saved.", link: link)
            case .upload(let file):
                let boundary = UUID().uuidString
                var bytes = Data("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8)
                bytes.append(try JSONSerialization.data(withJSONObject: ["name": file.name]))
                bytes.append(Data("\r\n--\(boundary)\r\nContent-Type: application/octet-stream\r\n\r\n".utf8))
                bytes.append(file.bytes)
                bytes.append(Data("\r\n--\(boundary)--\r\n".utf8))
                let result = try await call("https://www.googleapis.com/upload/drive/v3/files", required,
                    query: ["uploadType": "multipart"], method: "POST", upload: (bytes, "multipart/related; boundary=" + boundary))
                let id = try GoogleValidation.id(result["id"] as? String ?? "")
                return WorkspaceItem(title: "Upload complete.", link: URL(string: "https://drive.google.com/open?id=" + id))
            }
        } catch GoogleError.network { throw GoogleError.unknown }
    }

    private func change(_ event: GoogleEvent, _ required: Set<GooglePermission>) async throws -> WorkspaceItem {
        let path = calendar + "calendars/" + event.calendar.path + "/events"
        let target = path + "/" + event.id
        let create = event.change == .create, delete = event.change == .cancel
        var result = try await call(create ? path : target, required,
            query: ["conferenceDataVersion": "1", "sendUpdates": event.notify ? "all" : "none"],
            method: create ? "POST" : delete ? "DELETE" : "PATCH", json: delete ? nil : try event.payload(),
            etag: create ? nil : event.etag)
        if delete { return WorkspaceItem(title: "Google Calendar cancelled the event.") }
        guard result["id"] as? String == event.id else { throw GoogleError.unknown }
        let saved = create ? "Event scheduled." : "Event updated."
        guard event.addMeet else { return WorkspaceItem(title: saved, link: event.existingMeet) }
        for attempt in 0...4 {
            let data = result["conferenceData"] as? GoogleJSON
            let request = data?["createRequest"] as? GoogleJSON
            let status = (request?["status"] as? GoogleJSON)?["statusCode"] as? String
            let entries = data?["entryPoints"] as? [GoogleJSON] ?? []
            let uri = entries.first { $0["entryPointType"] as? String == "video" }?["uri"] as? String
            if status == "failure" { return WorkspaceItem(title: saved + " Meet generation failed.") }
            if status != "pending", let link = GoogleValidation.meeting(uri ?? result["hangoutLink"] as? String) {
                return WorkspaceItem(title: saved + " Your Meet link is ready.", link: link)
            }
            if attempt == 4 { break }
            try await Task.sleep(for: .seconds(1))
            do { result = try await call(target, required) }
            catch { try google.check(ticket); break }
        }
        return WorkspaceItem(title: saved + " Meet link unconfirmed. Check the existing event shortly.")
    }
}
