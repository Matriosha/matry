import AppKit
import FreefallClient
import SwiftUI

/// Only a physical review button can issue a one-use action for this account.
@MainActor
final class WorkspaceApproval {
    private let ticket: UUID
    private var action: GoogleAction?
    private let deadline = ContinuousClock.now.advanced(by: .seconds(120))

    fileprivate init(_ action: GoogleAction, ticket: UUID) {
        self.action = action
        self.ticket = ticket
    }

    func consume(ticket: UUID) throws -> GoogleAction {
        defer { action = nil }
        guard ticket == self.ticket, .now < deadline, let action else { throw GoogleError.cancelled }
        return action
    }

    #if DEBUG
    static func fixture(_ action: GoogleAction, ticket: UUID) -> WorkspaceApproval {
        WorkspaceApproval(action, ticket: ticket)
    }
    #endif
}

@MainActor
enum UserGesture {
    static var valid: Bool {
        guard let event = NSApp.currentEvent, let cg = event.cgEvent,
              [.leftMouseUp, .leftMouseDown, .keyDown, .keyUp].contains(event.type),
              !InjectedInput.shared.posting, !InjectedInput.isOurs(cg) else { return false }
        return cg.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid())
    }
}

@MainActor
final class WorkspacePanel: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = WorkspacePanel()
    let google = GoogleOAuthConnector.shared
    @Published var rows: [WorkspaceItem] = []
    @Published var status = ""
    @Published var action: GoogleAction?
    @Published var loading = false
    @Published var search = ""
    @Published var availableStart = Date()
    @Published var availableEnd = Date().addingTimeInterval(1800)
    @Published var query: WorkspaceQuery?
    private var hold: UUID?
    private var panel: NSPanel?
    private var work: Task<Void, Never>?
    private var session = UUID()
    private var operation = UUID()
    private var report: ((String) -> Void)?
    private var recentMeet: URL?

    private override init() {
        super.init()
        google.onReset = { [weak self] in
            self?.recentMeet = nil
            self?.panel?.close()
        }
    }

    func windowWillClose(_ notification: Notification) {
        work?.cancel()
        operation = UUID()
        panel?.contentView = nil
        panel = nil
        rows = []
        report = nil
        query = nil
        action = nil
        loading = false
        search = ""
        status = ""
        if let hold { ConnectorPrivacy.end(hold) }
        hold = nil
    }

    func close() { panel?.close() }

    @discardableResult
    func present(_ feedback: ((String) -> Void)? = nil) -> Bool {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            if loading || action != nil {
                feedback?("Finish or cancel the open Google request first.")
                return false
            }
        }
        guard google.isConnected, !google.busy else {
            feedback?("Connect Google in Settings under Connectors.")
            return false
        }
        session = google.generation
        report = feedback
        if panel == nil {
            hold = ConnectorPrivacy.begin()
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 540, height: 610),
                            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            p.title = "Matry · Google Workspace"
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = false
            p.level = .floating
            p.sharingType = .none
            p.minSize = NSSize(width: 460, height: 420)
            p.delegate = self
            p.contentView = NSHostingView(rootView: WorkspaceView(model: self))
            p.center()
            panel = p
        }
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
        return true
    }

    func propose(_ proposed: GoogleAction) {
        guard !loading else { return }
        action = proposed
        status = ""
        report?("Please review the details in Matry before confirming.")
    }

    func chooseFile() -> GoogleFile? {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let url = picker.url, session == google.generation else { return nil }
        do { return try GoogleFile(url) }
        catch { status = "Select a regular file up to 12 MB."; return nil }
    }

    func read(_ request: WorkspaceQuery, summary: Bool = false) {
        guard !loading, action == nil else { return }
        switch request {
        case .availability(let a, let b): availableStart = a; availableEnd = b
        case .inbox(let text, _), .files(_, let text), .calendar(_, _, _, let text, _): search = text
        default: search = ""
        }
        query = request
        rows = []
        status = "Checking Google…"
        run { api in
            var result = try await api.read(request)
            if summary {
                for index in result.indices { result[index].detail = WorkspaceText.summary(result[index].detail) }
            }
            return result
        }
    }

    private func run(write: Bool = false, _ execute: @escaping (GoogleWorkspaceAPI) async throws -> [WorkspaceItem]) {
        guard !loading, session == google.generation else { return }
        let api = GoogleWorkspaceAPI(google)
        let id = UUID()
        operation = id
        loading = true
        work = Task {
            defer { if operation == id { loading = false } }
            do {
                let result = try await execute(api)
                try google.check(api.ticket)
                guard operation == id else { return }
                rows = result
                if let link = result.compactMap(\.link).first(where: { $0.host == "meet.google.com" }) { recentMeet = link }
                status = result.isEmpty ? "No matches in this search." : ""
                report?(write ? result.first?.title ?? "Done." : result.isEmpty ? status : "Results are ready in Matry.")
            } catch {
                guard operation == id else { return }
                status = GoogleError.safe(error)
                report?(status)
            }
        }
    }

    fileprivate func confirm(_ snapshot: GoogleAction) {
        guard UserGesture.valid, action == snapshot, session == google.generation, !loading else {
            status = "Please click the confirmation button yourself."
            return
        }
        guard snapshot.permissions.isSubset(of: google.granted) else { status = GoogleError.permission.rawValue; return }
        let approval = WorkspaceApproval(snapshot, ticket: session)
        action = nil
        rows = []
        query = nil
        status = "Waiting for Google…"
        run(write: true) { api in [try await api.submit(approval)] }
    }

    func recentMeeting() -> Bool {
        guard let recentMeet else { return false }
        query = nil
        status = ""
        rows = [WorkspaceItem(title: "Last confirmed Meet link", link: recentMeet)]
        return true
    }
}

private struct WorkspaceView: View {
    @ObservedObject var model: WorkspacePanel
    @ObservedObject var google = GoogleOAuthConnector.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(google.connectedEmail, systemImage: "person.crop.circle")
                .font(.headline).lineLimit(2)
            if !model.status.isEmpty {
                HStack {
                    if model.loading { ProgressView().controlSize(.small) }
                    Text(verbatim: model.status)
                }
            }
            if let action = model.action {
                WorkspaceEditor(model: model, initial: action)
            } else {
                if let query = model.query { controls(query).disabled(model.loading) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(model.rows) { item in WorkspaceRow(item: item, model: model) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Button(model.loading ? "Close and stop waiting" : "Done") { model.close() }
            }
            Text("Private view · Capture and Mac control paused. Summaries stay on this Mac.")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity).workspaceGlass()
            .background(.regularMaterial)
    }

    @ViewBuilder func controls(_ query: WorkspaceQuery) -> some View {
        switch query {
        case .availability:
            DatePicker("Start", selection: $model.availableStart)
            DatePicker("End", selection: $model.availableEnd)
            Button("Check primary calendar") { model.read(.availability(model.availableStart, model.availableEnd)) }
        case .inbox(_, let count):
            HStack {
                TextField("Search Gmail", text: $model.search).onSubmit { model.read(.inbox(model.search, count)) }
                Button("Unread") { model.read(.inbox("is:unread in:inbox", count)) }
                Button("Compose") { model.propose(.email(GoogleMail(saveDraft: !google.allows(.send)))) }
            }
        case .calendar(let cal, let start, let end, _, let meet):
            Text("\(cal.name) · \(start.formatted()) – \(end.formatted())").font(.caption)
            if cal.id == "primary" {
                Button("Check availability") { model.read(.availability(Date(), Date().addingTimeInterval(1800))) }
            }
            HStack {
                TextField("Search events", text: $model.search).onSubmit {
                    model.read(.calendar(cal, start, end, model.search, meet))
                }
                if google.allows(.calendars) { Button("Calendars") { model.read(.calendars) } }
                if google.allows(.write) || google.allows(.scheduled) {
                    Button("New event") { model.propose(.event(GoogleEvent(calendar: cal, addMeet: meet || !google.allows(.write)))) }
                }
            }
        case .files(let doc, _):
            HStack {
                TextField("Search app-authorized files", text: $model.search).onSubmit { model.read(.files(doc, model.search)) }
                if doc && google.allows(.edit) { Button("New Doc") { model.propose(.document(GoogleDocument())) } }
                if !doc && google.allows(.upload) {
                    Button("Upload") { if let file = model.chooseFile() { model.propose(.upload(file)) } }
                }
            }
            Text("Only items created with or already shared with Matry appear here.").font(.caption)
        default: EmptyView()
        }
    }
}

private struct WorkspaceRow: View {
    let item: WorkspaceItem
    @ObservedObject var model: WorkspacePanel
    @ViewState var summarize = false
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(verbatim: item.title).font(.headline).textSelection(.enabled)
            Text(verbatim: summarize ? WorkspaceText.summary(item.detail) : item.detail)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if let link = item.link {
                Text(verbatim: link.absoluteString).textSelection(.enabled).font(.caption)
                HStack {
                    Button("Open") { if UserGesture.valid { NSWorkspace.shared.open(link) } }
                    if link.host == "meet.google.com" {
                        Button("Copy Meet link") {
                            guard UserGesture.valid else { return }
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(link.absoluteString, forType: .string)
                        }
                    }
                }
            }
            HStack {
                if let thread = item.thread { Button("Thread") { model.read(.thread(thread)) } }
                if let reply = item.reply {
                    Button("Reply") {
                        var draft = reply
                        draft.saveDraft = model.google.allows(.draft)
                        model.propose(.email(draft))
                    }
                }
                if let id = item.fileID, model.google.allows(.documents) {
                    Button("Read Doc") { model.read(.document(id)) }
                }
                if let d = item.document, model.google.allows(.edit) {
                    Button("Append text") { model.propose(.document(d)) }
                }
                if item.document != nil || item.thread != nil {
                    Button(summarize ? "Show original" : "Summarize locally") { summarize.toggle() }
                }
                if let e = item.event, model.google.allows(.write) {
                    Button("Edit or reschedule") { model.propose(.event(e)) }
                    Button("Cancel event") {
                        var deletion = e
                        deletion.change = .cancel
                        model.propose(.event(deletion))
                    }
                }
                if let cal = item.calendar {
                    Button("View next 7 days") {
                        model.read(.calendar(cal, Date(), Calendar.current.date(byAdding: .day, value: 7, to: Date())!, "", false))
                    }
                }
            }.controlSize(.small)
            Divider()
        }
    }
}

private struct WorkspaceEditor: View {
    @ObservedObject var model: WorkspacePanel
    @ViewState private var mail = GoogleMail()
    @ViewState private var event = GoogleEvent()
    @ViewState private var document = GoogleDocument()
    @ViewState private var review: GoogleAction?
    @ViewState private var warning = ""
    let initial: GoogleAction

    init(model: WorkspacePanel, initial: GoogleAction) {
        self.model = model
        self.initial = initial
        switch initial {
        case .email(let m): _mail = ViewState(initialValue: m)
        case .event(let e): _event = ViewState(initialValue: e)
        case .document(let d): _document = ViewState(initialValue: d)
        default: break
        }
    }

    var proposal: GoogleAction {
        switch initial {
        case .email: return .email(mail)
        case .event: return .event(event)
        case .document: return .document(document)
        default: return initial
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(review == nil ? proposal.title : "Review · " + proposal.title).font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let review { details(review) }
                    else { editor }
                }.frame(maxWidth: .infinity, alignment: .leading).textFieldStyle(.roundedBorder)
            }
            if !warning.isEmpty { Text(warning).foregroundStyle(.orange) }
            HStack {
                Button("Cancel") { model.close() }.keyboardShortcut(.cancelAction)
                Spacer()
                if let review {
                    Button("Edit") { self.review = nil }
                    Button(review.title) { model.confirm(review) }.buttonStyle(.borderedProminent)
                } else {
                    Button("Review") {
                        do {
                            let value = proposal
                            try value.validate()
                            guard value.permissions.isSubset(of: model.google.granted) else { throw GoogleError.permission }
                            warning = ""
                            model.action = value
                            review = value
                        } catch { warning = GoogleError.safe(error) }
                    }.buttonStyle(.borderedProminent)
                }
            }
        }
    }

    @ViewBuilder var editor: some View {
        switch initial {
        case .email:
            TextField("To · comma-separated addresses", text: $mail.to)
            TextField("Cc", text: $mail.cc)
            TextField("Bcc", text: $mail.bcc)
            TextField("Subject", text: $mail.subject)
            TextField("Message", text: $mail.body, axis: .vertical).lineLimit(5...20)
            Toggle("Save as draft instead of sending", isOn: $mail.saveDraft)
            if let file = mail.attachment {
                Button("Remove \(file.name)") { mail.attachment = nil }
            } else { Button("Attach a file") { mail.attachment = model.chooseFile() } }
        case .event:
            if event.change == .cancel { details(.event(event)) }
            else { eventEditor }
            Toggle("Notify guests by email", isOn: $event.notify)
        case .document:
            TextField("Document title", text: $document.title).disabled(document.id != nil)
            TextField("Text to add", text: $document.text, axis: .vertical).lineLimit(8...24)
        default: details(initial)
        }
    }

    var eventEditor: some View {
        Group {
            Text("Calendar · \(event.calendar.name)")
            TextField("Event title", text: $event.title)
            Picker("Time zone", selection: $event.zone) {
                ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0).tag($0) }
            }
            Group {
                DatePicker("Starts", selection: $event.start, displayedComponents: [.date, .hourAndMinute])
                DatePicker("Ends", selection: $event.end, displayedComponents: [.date, .hourAndMinute])
            }.environment(\.timeZone, TimeZone(identifier: event.zone) ?? .current)
            if event.needsAttendee { Text("Enter the confirmed guest email address to continue.").foregroundStyle(.orange) }
            TextField("Attendees · comma-separated addresses", text: $event.attendees)
            TextField("Location", text: $event.location)
            TextField("Description", text: $event.notes, axis: .vertical)
            if event.existingMeet == nil { Toggle("Add Google Meet", isOn: $event.addMeet) }
            Picker("Reminder", selection: $event.reminder) {
                Text("Keep current or default").tag(-1)
                ForEach([5, 10, 15, 30, 60, 1440], id: \.self) { Text("\($0) minutes before").tag($0) }
            }
            if event.change == .create {
                Picker("Repeat", selection: $event.frequency) {
                    Text("Once").tag("")
                    ForEach(["DAILY", "WEEKLY", "MONTHLY", "YEARLY"], id: \.self) { Text($0.capitalized).tag($0) }
                }
                if !event.frequency.isEmpty { Stepper("\(event.count) occurrences", value: $event.count, in: 2...100) }
            }
        }
    }

    @ViewBuilder func details(_ action: GoogleAction) -> some View {
        switch action {
        case .email(let m):
            line("From", model.google.connectedEmail)
            line("To", m.to)
            line("Cc", m.cc)
            line("Bcc", m.bcc)
            line("Subject", m.subject)
            line("Message", m.body)
            line("Attachment", m.attachment.map { "\($0.name) · \($0.bytes.count) bytes" } ?? "")
        case .event(let e):
            let formatter = Self.formatter(e.zone)
            line("Calendar", e.calendar.name + " · " + e.calendar.id)
            line("Title", e.title)
            line("Time", formatter.string(from: e.start) + " – " + formatter.string(from: e.end) + " · " + e.zone)
            line("Guests", e.attendees)
            if !e.originalGuests.isEmpty && e.originalGuests != e.attendees { line("Previous guests", e.originalGuests) }
            line("Location", e.location)
            line("Description", e.notes)
            line("Google Meet", e.existingMeet?.absoluteString ?? (e.addMeet ? "Request new link" : "None"))
            line("Email updates", e.notify ? "Notify all guests" : "No guest notifications requested")
            line("Reminder", e.reminder < 0 ? "Current or default" : "\(e.reminder) min before")
            line("Repeat", e.frequency.isEmpty ? "This occurrence" : "\(e.frequency) × \(e.count)")
        case .document(let d):
            line("Document", d.title)
            if let id = d.id { line("Document ID", id) }
            line("Text to append", d.text)
        case .upload(let file):
            line("New file in My Drive", "\(file.name) · \(file.bytes.count) bytes")
        case .instant: Text("Create one meeting link. No guests will be invited.")
        }
    }

    static func formatter(_ zone: String) -> DateFormatter {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: zone)
        f.dateStyle = .medium
        f.timeStyle = .long
        return f
    }
    func line(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: value.isEmpty ? "None" : value).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }
}
