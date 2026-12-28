import AppKit
import FreefallClient

enum WorkspaceCommand {
    static func usesApple(_ text: String, lane: VoiceIntentLane) -> Bool {
        let lower = text.lowercased()
        guard !lower.contains("google"), !lower.contains("gmail") else { return false }
        switch lane {
        case .calendarRead, .calendarCreate: return lower.contains("apple calendar") || lower.contains("icloud calendar")
        case .mailRead, .mailCompose: return lower.contains("apple mail") || lower.contains("macos mail")
        default: return false
        }
    }

    static func interval(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> (Date, Date) {
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        if text.contains("tomorrow") || text.contains("kal ") { return (tomorrow, calendar.date(byAdding: .day, value: 1, to: tomorrow)!) }
        if text.contains("today") || text.contains("aaj") { return (today, tomorrow) }
        return (now, calendar.date(byAdding: .day, value: 7, to: now)!)
    }

    static func event(_ text: String, meet: Bool, now: Date = Date(), calendar: Calendar = .current) -> GoogleEvent? {
        let lower = text.lowercased()
        let day = #"\b(today|tomorrow|aaj|kal)\b"#
        let time = #"\b(\d{1,2})(?::(\d{2}))?\s*(am|pm|baje)?\b"#
        guard let dayMatch = lower.range(of: day, options: .regularExpression),
              let pattern = try? NSRegularExpression(pattern: time) else { return nil }
        let ns = lower as NSString
        let matches = pattern.matches(in: lower, range: NSRange(location: 0, length: ns.length)).filter {
            $0.range(at: 2).location != NSNotFound || $0.range(at: 3).location != NSNotFound
        }
        guard matches.count == 1, let match = matches.first else { return nil }
        func part(_ n: Int) -> String { match.range(at: n).location == NSNotFound ? "" : ns.substring(with: match.range(at: n)) }
        guard var hour = Int(part(1)), hour < 24 else { return nil }
        let minute = Int(part(2)) ?? 0
        var suffix = part(3)
        if suffix == "baje" {
            guard lower.contains("subah") || lower.contains("shaam") else { return nil }
            suffix = lower.contains("subah") ? "am" : "pm"
        }
        guard minute < 60, suffix.isEmpty || (1...12).contains(hour) else { return nil }
        if suffix == "pm" && hour < 12 { hour += 12 }
        if suffix == "am" && hour == 12 { hour = 0 }
        let tomorrow = ["tomorrow","kal"].contains(String(lower[dayMatch]))
        guard let date = calendar.date(byAdding: .day, value: tomorrow ? 1 : 0, to: now),
              let start = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date, matchingPolicy: .strict),
              calendar.isDate(date, inSameDayAs: start), start > now else { return nil }
        let parsed = MailConnector.parseComposeRequest(text)
        var title = text
        for pattern in [#"(?i)^(?:matry[ ,]+)?(?:please )?(?:schedule|add|create|book|set)(?: an?)? +"#,
                        #"(?i)\b(?:today|tomorrow|aaj|kal|subah|shaam|schedule kar do)\b"#,
                        #"(?i)\b(?:at )?\d{1,2}(?::\d{2})?\s*(?:am|pm|baje)\b"#,
                        #"(?i)\b(?:at )?\d{1,2}:\d{2}\b"#] {
            title = title.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        title = title.split(whereSeparator: \.isWhitespace).joined(separator: " ").trimmingCharacters(in: .punctuationCharacters)
        var e = GoogleEvent(title: title.isEmpty ? "Meeting" : title, attendees: parsed.to,
                            start: start, end: start.addingTimeInterval(1800), zone: calendar.timeZone.identifier, addMeet: meet)
        e.needsAttendee = lower.contains("with ") || lower.contains("invite") || lower.contains("ke saath")
        if text.filter({ $0 == "@" }).count > 1 { e.attendees = ""; e.needsAttendee = true }
        return e
    }

    @MainActor
    static func run(_ text: String, lane: VoiceIntentLane, feedback: @escaping (String) -> Void) {
        guard !InjectedInput.shared.posting else { return }
        let lower = text.lowercased()
        if usesApple(text, lane: lane) {
            native(text, lane: lane, feedback: feedback)
            return
        }
        let panel = WorkspacePanel.shared
        let dates = interval(lower)
        func has(_ words: [String]) -> Bool { words.contains(where: lower.contains) }
        let meeting = lane == .googleMeet
        let schedule = lane == .calendarCreate || (meeting && has(["schedule ", "book ", "tomorrow", "today", "kal ", "aaj "]) &&
            !has(["find ", "next ", "reschedule", "cancel", "move ", "upcoming", "open ", "copy "]))
        if schedule {
            guard let event = event(text, meet: meeting) else {
                feedback("Please specify today or tomorrow and a time, such as tomorrow at 4 PM.")
                return
            }
            if panel.present(feedback) { panel.propose(.event(event)) }
            return
        }
        guard panel.present(feedback) else { return }
        switch lane {
        case .googleMeet where has(["instant", "create ", "make ", "start "]) && !has(["with ", "invite"]):
            panel.propose(.instant)
        case .calendarRead where has(["am i free", "availability"]):
            if let range = event(text, meet: false) {
                panel.read(.availability(range.start, range.end))
            } else {
                panel.read(.calendar(GoogleCalendar(), dates.0, dates.1, "", false))
                feedback("Choose Check availability and enter the exact time range.")
            }
        case .googleMeet, .calendarRead:
            if meeting && has(["copy ", "open "]) && !lower.contains("next") && panel.recentMeeting() { return }
            panel.read(.calendar(GoogleCalendar(), dates.0, dates.1, "", meeting))
            if has(["move ", "cancel ", "reschedule"]) { feedback("Select the exact event and review the change in Matry.") }
        case .mailCompose where !lower.contains("reply"):
            let draft = MailConnector.parseComposeRequest(text)
            let to = text.filter { $0 == "@" }.count == 1 ? draft.to : ""
            panel.propose(.email(GoogleMail(to: to, subject: draft.subject, body: draft.body,
                                          saveDraft: lower.contains("draft") || !panel.google.allows(.send))))
        case .mailRead, .mailCompose:
            var query = "in:inbox"
            if lower.contains("unread") { query += " is:unread" }
            if lower.contains("important") { query += " is:important" }
            if lower.contains("today") { query += " after:\(Int(dates.0.timeIntervalSince1970))" }
            if let range = lower.range(of: "search gmail for ") { query = String(lower[range.upperBound...]) }
            panel.read(.inbox(query, 5), summary: has(["summarize", "summarise"]))
            if lower.contains("reply") { feedback("Choose the exact email, then click Reply.") }
        case .googleFiles:
            if lower.contains("upload") {
                if let file = panel.chooseFile() { panel.propose(.upload(file)) }
                else if panel.status.isEmpty { panel.close() }
            } else if lower.contains("doc") && has(["create", "new ", "make ", "bana"]) {
                panel.propose(.document(GoogleDocument()))
                feedback("Enter the title and the exact notes to put in the document.")
            } else { panel.read(.files(lower.contains("doc"), "")) }
        default: panel.close()
        }
    }

    @MainActor
    private static func native(_ text: String, lane: VoiceIntentLane, feedback: @escaping (String) -> Void) {
        let mail = MailConnector.shared
        let calendar = CalendarConnector.shared
        switch lane {
        case .calendarRead: feedback(calendar.summaryForQuery(text))
        case .calendarCreate:
            guard calendar.isEnabled, calendar.isAuthorized, calendar.allowWrite else {
                feedback("Enable Apple Calendar and reviewed events in Connectors."); return
            }
            guard let event = event(text, meet: false), !event.needsAttendee else {
                feedback("Specify a title, today or tomorrow and a time. Use Google Calendar for invitations."); return
            }
            let hold = ConnectorPrivacy.begin()
            defer { ConnectorPrivacy.end(hold) }
            let alert = NSAlert()
            alert.messageText = "Add event to Apple Calendar?"
            alert.informativeText = "\(event.title)\n\(event.start.formatted()) – \(event.end.formatted())\n\(event.zone) · Default calendar"
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Confirm")
            guard alert.runModal() == .alertSecondButtonReturn, UserGesture.valid else { feedback("Cancelled."); return }
            do {
                _ = try calendar.createEvent(title: event.title, startDate: event.start)
                feedback("Event added to Apple Calendar.")
            } catch { feedback("Couldn’t add the event.") }
        case .mailRead:
            mail.fetchRecent(unreadOnly: text.lowercased().contains("unread"), completion: feedback)
        case .mailCompose:
            guard mail.isEnabled else { feedback("Enable Apple Mail in Connectors."); return }
            mail.pendingDraft = MailConnector.parseComposeRequest(text)
            feedback("Review the draft in the Matry menu.")
        default: break
        }
    }
}
