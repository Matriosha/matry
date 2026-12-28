import EventKit
import Foundation
import FreefallCore

/// Native macOS Calendar connector powered by `EventKit`.
///
/// Works with Apple Calendar, iCloud Calendar, and any Google/Outlook calendar
/// already synced in macOS System Settings → Internet Accounts — zero API keys needed.
final class CalendarConnector: ObservableObject, @unchecked Sendable {
    static let shared = CalendarConnector()

    let store = EKEventStore()

    @Published var isAuthorized = false
    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: "matry.connector.calendar.enabled") }
    }
    @Published var allowWrite: Bool {
        didSet { UserDefaults.standard.set(allowWrite, forKey: "matry.connector.calendar.write") }
    }
    @Published var notifyUpcoming: Bool {
        didSet { UserDefaults.standard.set(notifyUpcoming, forKey: "matry.connector.calendar.notify") }
    }
    @Published var upcomingEvents: [UpcomingEvent] = []
    @Published var statusMessage = "Not connected"

    private var reminderTimer: Timer?
    private var notifiedEventIDs: Set<String> = []

    struct UpcomingEvent: Identifiable, Equatable {
        let id: String
        let title: String
        let startDate: Date
        let endDate: Date
        let isAllDay: Bool
        let calendarName: String
        let location: String?

        var spokenSummary: String {
            let fmt = DateFormatter()
            fmt.dateFormat = Calendar.current.isDateInToday(startDate) ? "h:mm a" : "EEEE 'at' h:mm a"
            let timeStr = isAllDay ? "all day" : fmt.string(from: startDate)
            let loc = (location?.isEmpty == false) ? " at \(location!)" : ""
            return "\(title) (\(timeStr)\(loc))"
        }
    }

    init() {
        isEnabled = UserDefaults.standard.bool(forKey: "matry.connector.calendar.enabled")
        allowWrite = UserDefaults.standard.object(forKey: "matry.connector.calendar.write") as? Bool ?? false
        notifyUpcoming = UserDefaults.standard.object(forKey: "matry.connector.calendar.notify") as? Bool ?? false
        refreshAuthStatus()
    }

    func refreshAuthStatus() {
        let status = EKEventStore.authorizationStatus(for: .event)
        let ok: Bool
        if #available(macOS 14.0, *) {
            ok = (status == .fullAccess || status == .authorized)
        } else {
            ok = (status == .authorized)
        }
        DispatchQueue.main.async {
            self.isAuthorized = ok
            if ok && self.isEnabled {
                self.statusMessage = "Connected"
                self.refreshUpcoming()
                self.startReminderWatcher()
            } else if ok {
                self.statusMessage = "Allowed (toggle ON to enable)"
            } else {
                self.statusMessage = "Not connected"
            }
        }
    }

    func requestAccess(completion: ((Bool) -> Void)? = nil) {
        let finish: (Bool, Error?) -> Void = { [weak self] granted, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isAuthorized = granted
                if granted {
                    self.isEnabled = true
                    self.statusMessage = "Connected"
                    self.refreshUpcoming()
                    self.startReminderWatcher()
                } else {
                    self.statusMessage = error?.localizedDescription ?? "Calendar access denied — allow in System Settings → Privacy & Security → Calendars."
                }
                completion?(granted)
            }
        }
        if #available(macOS 14.0, *) {
            store.requestFullAccessToEvents(completion: finish)
        } else {
            store.requestAccess(to: .event, completion: finish)
        }
    }

    func refreshUpcoming(days: Int = 7) {
        guard isAuthorized else { return }
        let start = Date()
        let end = Calendar.current.date(byAdding: .day, value: days, to: start) ?? start.addingTimeInterval(86400 * 7)
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let found = store.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .prefix(20)
            .map { ev in
                UpcomingEvent(
                    id: ev.eventIdentifier ?? UUID().uuidString,
                    title: ev.title ?? "Untitled event",
                    startDate: ev.startDate,
                    endDate: ev.endDate,
                    isAllDay: ev.isAllDay,
                    calendarName: ev.calendar?.title ?? "Calendar",
                    location: ev.location
                )
            }
        DispatchQueue.main.async {
            self.upcomingEvents = Array(found)
        }
    }

    func summaryForQuery(_ query: String) -> String {
        guard isEnabled && isAuthorized else {
            return "Calendar connector isn't connected yet. Open Settings → Connectors and click Connect Calendar."
        }
        let lower = query.lowercased()
        let cal = Calendar.current
        let now = Date()
        let end: Date
        let label: String
        if lower.contains("tomorrow") {
            let tomStart = cal.startOfDay(for: cal.date(byAdding: .day, value: 1, to: now)!)
            end = cal.date(byAdding: .day, value: 1, to: tomStart)!
            let predicate = store.predicateForEvents(withStart: tomStart, end: end, calendars: nil)
            let list = store.events(matching: predicate).sorted { $0.startDate < $1.startDate }
            if list.isEmpty { return "Your calendar is clear tomorrow." }
            let lines = list.prefix(5).map { ev in
                let f = DateFormatter(); f.dateFormat = "h:mm a"
                return "• \(ev.title ?? "Event") — \(ev.isAllDay ? "All day" : f.string(from: ev.startDate))"
            }
            return "Tomorrow's events:\n" + lines.joined(separator: "\n")
        } else if lower.contains("today") {
            end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))!
            label = "today"
        } else {
            end = cal.date(byAdding: .day, value: 7, to: now)!
            label = "in the next 7 days"
        }
        let predicate = store.predicateForEvents(withStart: now, end: end, calendars: nil)
        let list = store.events(matching: predicate).sorted { $0.startDate < $1.startDate }
        if list.isEmpty {
            return "You have no upcoming events \(label)."
        }
        let lines = list.prefix(5).map { ev in
            let f = DateFormatter()
            f.dateFormat = cal.isDateInToday(ev.startDate) ? "h:mm a" : "EEE d MMM, h:mm a"
            return "• \(ev.title ?? "Event") — \(ev.isAllDay ? "All day" : f.string(from: ev.startDate))"
        }
        return "Upcoming events \(label):\n" + lines.joined(separator: "\n")
    }

    func createEvent(title: String, startDate: Date, durationMinutes: Int = 30, notes: String? = nil) throws -> UpcomingEvent {
        guard isEnabled && isAuthorized else {
            throw NSError(domain: "MatryCalendar", code: 1, userInfo: [NSLocalizedDescriptionKey: "Calendar connector is not connected."])
        }
        guard allowWrite else {
            throw NSError(domain: "MatryCalendar", code: 2, userInfo: [NSLocalizedDescriptionKey: "Calendar write permission is turned off in Settings → Connectors."])
        }
        let ev = EKEvent(eventStore: store)
        ev.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        ev.startDate = startDate
        ev.endDate = startDate.addingTimeInterval(Double(max(15, durationMinutes) * 60))
        ev.notes = notes
        ev.calendar = store.defaultCalendarForNewEvents
        try store.save(ev, span: .thisEvent, commit: true)
        refreshUpcoming()
        return UpcomingEvent(
            id: ev.eventIdentifier ?? UUID().uuidString,
            title: ev.title ?? title,
            startDate: ev.startDate,
            endDate: ev.endDate,
            isAllDay: false,
            calendarName: ev.calendar?.title ?? "Calendar",
            location: ev.location
        )
    }

    /// Parses natural calendar creation phrases like "add meeting with Jamie tomorrow at 4 pm".
    static func parseEventRequest(_ raw: String) -> (title: String, start: Date)? {
        let lower = raw.lowercased()
        let cal = Calendar.current
        let now = Date()

        // Base date: tomorrow or today
        var base = now
        if lower.contains("tomorrow") {
            base = cal.date(byAdding: .day, value: 1, to: now) ?? now
        }

        // Extract time like "4 pm", "4:30pm", "10 am", "16:00"
        var hour = 10
        var minute = 0
        if let regex = try? NSRegularExpression(pattern: #"\b(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\b"#) {
            let ns = lower as NSString
            let matches = regex.matches(in: lower, range: NSRange(location: 0, length: ns.length))
            for m in matches {
                let hStr = ns.substring(with: m.range(at: 1))
                let minStr = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)) : "0"
                let ampm = m.range(at: 3).location != NSNotFound ? ns.substring(with: m.range(at: 3)) : ""
                guard var h = Int(hStr), let mn = Int(minStr), h <= 23, mn <= 59 else { continue }
                if ampm.isEmpty && m.range(at: 2).location == NSNotFound { continue }
                if ampm == "pm" && h < 12 { h += 12 }
                if ampm == "am" && h == 12 { h = 0 }
                hour = h
                minute = mn
                break
            }
        }
        var comps = cal.dateComponents([.year, .month, .day], from: base)
        comps.hour = hour
        comps.minute = minute
        guard let start = cal.date(from: comps) else { return nil }

        // Clean title
        var title = raw
        let noisePatterns = [
            #"(?i)^(hey |hi |ok |okay )?(matry[, ]+)?"#,
            #"(?i)(please |can you |could you )?(add|schedule|create|put|set)\s+(an?\s+)?(event|meeting|call|reminder)?\s*(on|to|in)?\s*(my\s+)?(calendar)?\s*"#,
            #"(?i)\b(today|tomorrow)\b"#,
            #"(?i)\bat\s+\d{1,2}(:\d{2})?\s*(am|pm)?\b"#,
            #"(?i)\s+(on my calendar|to my calendar|in my calendar)\s*$"#,
        ]
        for pat in noisePatterns {
            title = title.replacingOccurrences(of: pat, with: " ", options: .regularExpression)
        }
        title = title.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if title.isEmpty { title = "New Event" }
        return (title.prefix(1).uppercased() + title.dropFirst(), start)
    }

    // MARK: - Proactive 15-minute reminders

    func startReminderWatcher() {
        DispatchQueue.main.async {
            self.reminderTimer?.invalidate()
            guard self.isEnabled && self.isAuthorized && self.notifyUpcoming else { return }
            self.reminderTimer = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
                self?.checkUpcomingReminders()
            }
        }
    }

    private func checkUpcomingReminders() {
        guard isEnabled && isAuthorized && notifyUpcoming else { return }
        let now = Date()
        let soon = now.addingTimeInterval(15 * 60)
        let predicate = store.predicateForEvents(withStart: now, end: soon, calendars: nil)
        for ev in store.events(matching: predicate) {
            guard !ev.isAllDay, let id = ev.eventIdentifier, !notifiedEventIDs.contains(id) else { continue }
            notifiedEventIDs.insert(id)
            let mins = max(1, Int(ev.startDate.timeIntervalSince(now) / 60.0))
            let title = ev.title ?? "Upcoming event"
            TaskNotifier.shared.notifyDone(
                task: FreefallCore.TaskUpdated(taskID: "cal.\(id)", state: "done", title: "Upcoming in \(mins) min"),
                bodyOverride: "\(title)"
            )
        }
    }
}
