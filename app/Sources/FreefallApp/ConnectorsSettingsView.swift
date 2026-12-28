import AppKit
import FreefallClient
import SwiftUI

struct ConnectorsSettingsSection: View {
    @ObservedObject var google = GoogleOAuthConnector.shared
    @ObservedObject var calendar = CalendarConnector.shared
    @ObservedObject var mail = MailConnector.shared
    @ViewState private var checkResult: String?
    @ViewState private var expanded: GoogleService?
    @ViewState private var selected = Set<GooglePermission>()
    @ViewState private var confirmDisconnect = false
    @ViewState private var privacy: UUID?

    var body: some View {
        Form {
            Section(header: FormHeader("Google Account")) {
                HStack {
                    Image(systemName: google.isConnected ? "person.crop.circle.badge.checkmark" : "person.crop.circle")
                        .font(.title).foregroundStyle(P.canopy)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(google.isConnected ? google.connectedEmail : "Google Workspace").font(.headline)
                        Text(google.statusMessage).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if google.busy {
                        ProgressView().controlSize(.small)
                        if google.isAuthenticating { Button("Cancel") { google.cancelSignIn() } }
                    } else if google.removalPending {
                        Button("Retry local removal") {
                            if UserGesture.valid { Task { await google.disconnect(revoke: false) } }
                        }
                    } else if !google.isConnected {
                        Button("Connect with Google") { connect() }
                            .buttonStyle(.borderedProminent).disabled(!google.configured)
                    }
                }
                if google.isConnected {
                    HStack {
                        Button("Reconnect") { connect() }
                        Button("Switch account") { connect(switching: true) }
                        Spacer()
                        Button("Disconnect", role: .destructive) { confirmDisconnect = true }
                    }.controlSize(.small).disabled(google.busy)
                }
                if google.awaitingBrowserClose {
                    Text("Close the sign-in tab before resuming screen capture and Mac control.").foregroundStyle(.orange)
                    Button("I closed the sign-in tab") {
                        if UserGesture.valid { google.browserClosed() }
                    }
                }
                if google.legacyItems {
                    Text("A previous version saved Google access separately. Remove it here and revoke its old grant in Google Account.")
                        .font(.caption)
                    Button("Remove old sign-in from this Mac") {
                        if UserGesture.valid { google.removeLegacyItems() }
                    }
                }
                Text("Choose services below. Google will ask for the full selection each time you change permissions. Your files and mail aren’t sent to AI providers by these connectors.")
                    .font(.caption).foregroundStyle(.secondary)
                if google.isConnected && selected != google.enabled {
                    Button("Apply permissions with Google") { connect() }.disabled(google.busy)
                }
                Text("Live Call uses on-device dictation for connected Google accounts. Screen sharing, cloud microphone streaming and Mac control pause while this pane or a private review is open.")
                    .font(.caption).foregroundStyle(.secondary)
                Link("Review access in Google Account", destination: URL(string: "https://myaccount.google.com/connections")!)
            }
            Section(header: FormHeader("Services and permissions")) {
                ForEach(GoogleService.allCases, id: \.self) { service in
                    card(service).disabled(google.busy || google.removalPending)
                }
            }
            // MARK: Native macOS services
            Section(header: FormHeader("Native macOS Calendar (iCloud / Synced)")) {
                HStack(spacing: 10) {
                    Image(systemName: "calendar")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(calendar.isAuthorized && calendar.isEnabled ? P.landed : P.canopy)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Apple Calendar (EventKit)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(P.ink)
                        Text(calendar.statusMessage)
                            .font(T.caption)
                            .foregroundStyle(P.ink2)
                    }
                    Spacer()
                    if calendar.isAuthorized {
                        Button("Refresh") {
                            calendar.refreshUpcoming()
                            checkResult = calendar.summaryForQuery("upcoming")
                        }
                        .buttonStyle(SecondaryButton())
                    } else {
                        Button("Connect") {
                            calendar.requestAccess()
                        }
                        .buttonStyle(SecondaryButton())
                    }
                }
                if calendar.isAuthorized {
                    Toggle("Enable Apple Calendar", isOn: $calendar.isEnabled)
                    Toggle("Allow reviewed event creation", isOn: $calendar.allowWrite)
                    Toggle("Notify 15 min before upcoming events", isOn: $calendar.notifyUpcoming)
                }
            }

            // MARK: Built-in macOS Mail Connector
            Section(header: FormHeader("Native macOS Mail")) {
                HStack(spacing: 10) {
                    Image(systemName: "envelope.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(mail.isEnabled ? P.canopy : P.ink3)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("macOS Mail App")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(P.ink)
                        Text(mail.statusMessage)
                            .font(T.caption)
                            .foregroundStyle(P.ink2)
                    }
                    Spacer()
                    Button("Check Inbox") {
                        mail.fetchRecent(unreadOnly: false, limit: 5) { summary in
                            checkResult = summary
                        }
                    }
                    .buttonStyle(SecondaryButton())
                }
                Toggle("Enable macOS Mail", isOn: $mail.isEnabled)
                Toggle("Allow reviewed sending", isOn: $mail.allowSend)
            }

            if let res = checkResult {
                Section(header: FormHeader("Connector Result")) {
                    Text(res)
                        .font(T.callout)
                        .foregroundStyle(P.ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Clear") { checkResult = nil }
                        .buttonStyle(LinkButton())
                }
            }

        }
        .onAppear {
            selected = google.enabled
            calendar.refreshAuthStatus()
            if privacy == nil { privacy = ConnectorPrivacy.begin() }
        }
        .onDisappear {
            if let privacy { ConnectorPrivacy.end(privacy) }
            privacy = nil
        }
        .onChange(of: google.enabled) { _, new in selected = new }
        .confirmationDialog("Disconnect all Google services?", isPresented: $confirmDisconnect) {
            Button("Revoke Google access and disconnect", role: .destructive) {
                if UserGesture.valid { Task { await google.disconnect(revoke: true) } }
            }
            Button("Disconnect on this Mac only") {
                if UserGesture.valid { Task { await google.disconnect(revoke: false) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Revocation removes Matry’s Google authorization across services. Disconnecting locally only removes the saved session on this Mac.")
        }
    }

    func connect(switching: Bool = false) {
        guard UserGesture.valid, !google.awaitingBrowserClose else { return }
        google.signIn(selected, switching: switching)
    }

    func card(_ service: GoogleService) -> some View {
        let active = service.permissions.filter(google.enabled.contains)
        let granted = active.filter(google.allows)
        let requested = service.permissions.filter(selected.contains)
        let state = google.isAuthenticating ? google.statusMessage :
            active.isEmpty ? "Not connected" : granted.isEmpty ? "Permission required" :
            granted.count == active.count ? "Connected" : "Limited access"
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                if let path = Bundle.main.path(forResource: String(describing: service), ofType: "png", inDirectory: "Google"),
                   let icon = NSImage(contentsOfFile: path) {
                    Image(nsImage: icon).resizable().frame(width: 24, height: 24)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(service.rawValue).font(.headline)
                    Text(active.isEmpty ? state : state + " · " + google.connectedEmail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(expanded == service ? "Done" : active.isEmpty ? "Connect" : "Manage access") {
                    expanded = expanded == service ? nil : service
                }.controlSize(.small)
            }
            Text((granted.isEmpty ? service.permissions : granted).map(\.rawValue).joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if expanded == service {
                ForEach(service.permissions, id: \.self) { permission in
                    Toggle(permission.rawValue, isOn: Binding(get: { selected.contains(permission) }, set: { value in
                        if value { selected.insert(permission) } else { selected.remove(permission) }
                    }))
                }
                Text(permissionNote(service)).font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button(active.isEmpty ? "Connect with Google" : "Reconnect") { connect() }
                        .disabled(!google.configured || requested.isEmpty).buttonStyle(.borderedProminent)
                    if !active.isEmpty {
                        Button("Disconnect locally") {
                            if UserGesture.valid { google.disable(service) }
                        }
                    }
                }.controlSize(.small)
            }
            if !granted.isEmpty {
                HStack {
                    ForEach(granted.filter { $0 != .calendars }, id: \.self) { permission in
                        Button(buttonTitle(permission)) { open(permission) }
                    }
                }.controlSize(.small)
            }
        }.padding(12).workspaceGlass()
    }

    func permissionNote(_ service: GoogleService) -> String {
        switch service {
        case .gmail: return "Google’s draft permission also permits sending. Matry requires the send switch and your approval for every message."
        case .meet: return "Scheduling requires owned Calendar event access. Instant links use a separate Meet permission."
        case .calendar: return "Only calendars you own. Choose another calendar from the schedule."
        case .drive, .docs: return "Google grants read and write access to app-authorized files together. Matry enforces each switch locally."
        }
    }

    func buttonTitle(_ p: GooglePermission) -> String {
        switch p {
        case .mailRead: return "Inbox"
        case .send: return "Compose"
        case .draft: return "Draft"
        case .events: return "Schedule"
        case .write: return "New event"
        case .scheduled: return "Schedule Meet"
        case .instant: return "Instant Meet"
        case .files, .documents: return "Select file"
        case .upload: return "Upload"
        case .edit: return "New Doc"
        case .calendars: return "Calendars"
        }
    }

    func open(_ permission: GooglePermission) {
        let panel = WorkspacePanel.shared
        guard UserGesture.valid, panel.present() else { return }
        switch permission {
        case .mailRead: panel.read(.inbox("in:inbox", 5))
        case .draft, .send: panel.propose(.email(GoogleMail(saveDraft: permission == .draft)))
        case .events: panel.read(.calendar(GoogleCalendar(), Date(), Calendar.current.date(byAdding: .day, value: 7, to: Date())!, "", false))
        case .write, .scheduled: panel.propose(.event(GoogleEvent(addMeet: permission == .scheduled)))
        case .instant: panel.propose(.instant)
        case .files, .documents: panel.read(.files(permission == .documents, ""))
        case .edit: panel.propose(.document(GoogleDocument()))
        case .upload:
            if let file = panel.chooseFile() { panel.propose(.upload(file)) } else if panel.status.isEmpty { panel.close() }
        case .calendars: panel.read(.calendars)
        }
    }
}

extension View {
    @ViewBuilder func workspaceGlass() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            glassEffect(.regular, in: .rect(cornerRadius: 16))
        } else {
            background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
        #else
        background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        #endif
    }
}
