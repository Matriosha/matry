import FreefallClient
import FreefallCore
import SwiftUI

/// Rich "About You & Memory" dashboard inside Settings:
/// Profile, Friends & Contacts (with voice aliases), Learned Facts, Preferences,
/// Auto-learn, and Empathy & Humor toggles.
struct MemoryDashboardView: View {
    @ObservedObject var state: AppState
    @ViewState private var contents = MemoryStore.Contents()
    @ViewState private var profile = MemoryStore.Profile()

    @ViewState private var newFriendName = ""
    @ViewState private var newFriendRelation = "Friend"
    @ViewState private var newFriendAliases = ""
    @ViewState private var newFriendApp = "WhatsApp"

    @ViewState private var newFact = ""
    @ViewState private var profileSaved = false

    private let appChoices = ["WhatsApp", "Messages", "Mail", "Slack", "Telegram"]
    private let relationChoices = ["Best Friend", "Friend", "Family", "Partner", "Colleague", "Client", "Manager"]

    var body: some View {
        Group {
            // 1. Master toggle + empathy/auto-learn
            Section(header: FormHeader("Personal Intelligence & Memory")) {
                Toggle(isOn: $state.companion.memoryEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Remember me across sessions")
                        Text("Profile and recent task context may be shared with your chosen AI provider. Keep credentials out of memory.")
                            .font(Theme.Typography.callout)
                            .foregroundStyle(Theme.Palette.ink2)
                    }
                }
                Toggle("Auto-learn facts & friends from conversations", isOn: $profile.autoLearnEnabled)
                    .onChange(of: profile.autoLearnEnabled) { _, _ in saveProfile() }
                    .disabled(!state.companion.memoryEnabled)
                Toggle("Emotional empathy & gentle humor", isOn: $profile.empathyEnabled)
                    .onChange(of: profile.empathyEnabled) { _, _ in saveProfile() }
                    .disabled(!state.companion.memoryEnabled)
            }

            // 2. About You (Profile)
            Section(header: FormHeader("About You")) {
                TextField("Your name", text: $profile.name)
                    .onSubmit { saveProfile() }
                TextField("What should Matry call you? (e.g. Admin, your name)", text: $profile.callMe)
                    .onSubmit { saveProfile() }
                TextField("Profession / role (e.g. Software Developer)", text: $profile.profession)
                    .onSubmit { saveProfile() }
                TextField("Currently working on", text: $profile.doingNow)
                    .onSubmit { saveProfile() }
                TextField("Favorites (e.g. Cricket, chai, lo-fi music)", text: $profile.favorites)
                    .onSubmit { saveProfile() }
                Picker("Personality tone", selection: $profile.tone) {
                    ForEach(MemoryStore.PersonaTone.allCases) { t in
                        Text(t.label).tag(t)
                    }
                }
                .onChange(of: profile.tone) { _, _ in saveProfile() }
                HStack(spacing: 10) {
                    if profileSaved {
                        Label("Saved", systemImage: "checkmark.circle.fill")
                            .font(Theme.Typography.callout)
                            .foregroundStyle(Color(red: 0.14, green: 0.65, blue: 0.36))
                            .transition(.opacity)
                    }
                    Spacer()
                    Button(profileSaved ? "Saved" : "Save Profile") { saveProfile() }
                        .buttonStyle(.borderedProminent)
                }
                .animation(.easeInOut(duration: 0.2), value: profileSaved)
            }
            .disabled(!state.companion.memoryEnabled)

            // 3. Friends & Contacts (fixes STT mishearings like Jaime -> Jamie)
            Section(header: FormHeader("Friends & People")) {
                Text("Matry automatically maps voice aliases (like \"Jaime\" or \"Jaimie\") to the right person and opens their preferred app without confusion.")
                    .font(Theme.Typography.callout)
                    .foregroundStyle(Theme.Palette.ink2)

                if contents.people.isEmpty {
                    Text("No friends saved yet. Add someone below or say \"My best friend is Jamie\".")
                        .font(Theme.Typography.callout)
                        .foregroundStyle(Theme.Palette.ink3)
                } else {
                    ForEach(contents.people) { person in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(person.displayName)
                                        .font(Theme.Typography.body)
                                        .fontWeight(.semibold)
                                    Text(person.relationship)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Theme.Palette.sky)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(Theme.Palette.sky.opacity(0.14)))
                                    Text(person.preferredApp)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(Theme.Palette.ink2)
                                }
                                if !person.aliases.isEmpty {
                                    Text("Also heard as: \(person.aliases.joined(separator: ", "))")
                                        .font(Theme.Typography.caption)
                                        .foregroundStyle(Theme.Palette.ink3)
                                }
                            }
                            Spacer()
                            Button(role: .destructive) {
                                state.memory.removePerson(id: person.id)
                                reload()
                                state.sendMemory()
                            } label: {
                                Image(systemName: "trash").font(.system(size: 11))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.Palette.ink3)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        TextField("Name (e.g. Jamie)", text: $newFriendName)
                        Picker("Role", selection: $newFriendRelation) {
                            ForEach(relationChoices, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 110)
                    }
                    HStack(spacing: 8) {
                        TextField("Aliases / typos (comma-separated, e.g. Jaime, Jaimie)", text: $newFriendAliases)
                        Picker("App", selection: $newFriendApp) {
                            ForEach(appChoices, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 105)
                        Button("Add") { addFriend() }
                            .disabled(newFriendName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .padding(.top, 4)
            }
            .disabled(!state.companion.memoryEnabled)

            // 4. Learned Facts & Preferences
            Section(header: FormHeader("Learned Facts & Preferences")) {
                HStack(spacing: 8) {
                    TextField("Add a fact (e.g. I prefer dark mode)", text: $newFact)
                        .onSubmit { addFact() }
                    Button("Add") { addFact() }
                        .disabled(newFact.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if contents.facts.isEmpty && contents.preferences.isEmpty && contents.tasks.isEmpty {
                    Text("Nothing remembered yet.")
                        .font(Theme.Typography.callout)
                        .foregroundStyle(Theme.Palette.ink3)
                } else {
                    ForEach(contents.facts) { e in
                        HStack {
                            Text(e.text).font(Theme.Typography.callout)
                            Spacer()
                            Button {
                                state.memory.removeFact(e)
                                reload()
                                state.sendMemory()
                            } label: {
                                Image(systemName: "xmark.circle.fill").font(.system(size: 12))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.Palette.ink3)
                        }
                    }
                    ForEach(contents.preferences) { e in
                        HStack {
                            Text("Preference: \(e.text)").font(Theme.Typography.callout).foregroundStyle(Theme.Palette.ink2)
                            Spacer()
                            Button {
                                state.memory.removePreference(e)
                                reload()
                                state.sendMemory()
                            } label: {
                                Image(systemName: "xmark.circle.fill").font(.system(size: 12))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.Palette.ink3)
                        }
                    }
                }

                Button("Clear profile and recent tasks", role: .destructive) {
                    state.clearMemory()
                    reload()
                }
                .disabled(contents.isEmpty)
            }

            SuperMindVaultSection(state: state)
        }
        .onAppear { reload() }
    }

    private func reload() {
        contents = state.memory.load()
        profile = contents.profile
    }

    private func saveProfile() {
        state.memory.updateProfile(profile)
        contents = state.memory.contents
        state.sendMemory()
        profileSaved = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            profileSaved = false
        }
    }

    private func addFriend() {
        let name = newFriendName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let aliases = newFriendAliases
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        state.memory.upsertPerson(.init(
            displayName: name,
            relationship: newFriendRelation,
            aliases: aliases,
            preferredApp: newFriendApp
        ))
        newFriendName = ""
        newFriendAliases = ""
        reload()
        state.sendMemory()
    }

    private func addFact() {
        let text = newFact.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        _ = state.memory.addFact(text)
        newFact = ""
        reload()
        state.sendMemory()
    }
}

/// Local SQLite + FTS5 **Super Mind** knowledge vault inside Settings → Memory & You.
struct SuperMindVaultSection: View {
    @ObservedObject var state: AppState
    @ObservedObject private var mind = SuperMindController.shared
    @AppStorage("matry.localMindRecall") private var localRecall = false
    @ViewState private var privacyHold: UUID?
    @ViewState private var confirmClear = false
    @ViewState private var searchQuery = ""
    @ViewState private var selectedCategory = ""
    @ViewState private var newCategory = "business"
    @ViewState private var newTitle = ""
    @ViewState private var newBody = ""

    var body: some View {
        Section(header: FormHeader("Super Mind Vault (Local SQLite · \(mind.totalCount) saved)")) {
            Text("Store long business context, project specs, call summaries, and decisions locally (up to 12,000 chars each). Super Mind notes and search index are encrypted on this Mac. Keep the Keychain key to retain access. Avoid sensitive information.")
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.Palette.ink2)

            Toggle("Use relevant notes in local Live Call answers", isOn: $localRecall)
                .disabled(!state.companion.memoryEnabled)
            // Search + category filter
            HStack(spacing: 8) {
                TextField("Search Super Mind…", text: $searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { refresh() }
                Button("Search") { refresh() }
                    .buttonStyle(SecondaryButton())
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(SuperMindController.categories, id: \.id) { cat in
                        Button(cat.label) {
                            selectedCategory = cat.id
                            refresh()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: selectedCategory == cat.id ? .semibold : .regular))
                        .foregroundStyle(selectedCategory == cat.id ? .white : Theme.Palette.ink2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(selectedCategory == cat.id ? Theme.Palette.canopy : Color.primary.opacity(0.06)))
                    }
                }
            }

            // Add new Super Mind entry
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Picker("Type", selection: $newCategory) {
                        Text("Business").tag("business")
                        Text("Project").tag("project")
                        Text("Summary").tag("summary")
                        Text("Decision").tag("decision")
                        Text("Person").tag("person")
                        Text("Fact").tag("fact")
                    }
                    .frame(width: 145)
                    TextField("Short title (optional)", text: $newTitle)
                        .textFieldStyle(.roundedBorder)
                }
                TextField("Details (business info, goals, call summary, decisions…)", text: $newBody, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(2...5)
                HStack {
                    Button("Save to Super Mind") {
                        let body = newBody.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !body.isEmpty else { return }
                        state.session?.saveMind(
                            body: body,
                            category: newCategory,
                            title: newTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                            source: "settings",
                            pinned: newCategory == "business"
                        )
                        newTitle = ""
                        newBody = ""
                    }
                    .buttonStyle(PrimaryButton())
                    .disabled(newBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let note = mind.statusNote {
                        Text(note).font(Theme.Typography.caption).foregroundStyle(Theme.Palette.ink2).lineLimit(1)
                    }
                    Spacer()
                    Button("Clear Vault", role: .destructive) {
                        confirmClear = true
                    }
                    .disabled(mind.totalCount == 0)
                    .alert("Delete all Super Mind notes?", isPresented: $confirmClear) {
                        Button("Cancel", role: .cancel) {}
                        Button("Delete all", role: .destructive) { state.session?.clearMind() }
                    }
                }
            }

            // Saved entries
            if mind.entries.isEmpty {
                Text("No Super Mind memories match yet. Say \"Remember this summary\" on a call or add your business above.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.Palette.ink3)
            } else {
                ForEach(mind.entries.prefix(20)) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(item.category.uppercased())
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(Theme.Palette.canopy)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Theme.Palette.canopy.opacity(0.14)))
                            Text(item.title)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.Palette.ink)
                                .lineLimit(1)
                            Spacer()
                            Button {
                                state.session?.pinMind(id: item.id, pinned: !item.pinned)
                            } label: {
                                Image(systemName: item.pinned ? "pin.fill" : "pin")
                                    .font(.system(size: 11))
                                    .foregroundStyle(item.pinned ? Theme.Palette.canopy : Theme.Palette.ink3)
                            }
                            .buttonStyle(.plain)
                            .help(item.pinned ? "Unpin" : "Pin so Matry always remembers this")
                            Button {
                                state.session?.deleteMind(id: item.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.Palette.ink3)
                            }
                            .buttonStyle(.plain)
                            .help("Delete memory")
                        }
                        Text(item.body)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Theme.Palette.ink2)
                            .lineLimit(3)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .disabled(state.session?.canAccessMind != true)
        .onAppear {
            if privacyHold == nil { privacyHold = ConnectorPrivacy.begin() }
            refresh()
        }
        .onDisappear {
            if let privacyHold { ConnectorPrivacy.end(privacyHold) }
            privacyHold = nil
            mind.entries.removeAll()
        }
    }

    private func refresh() {
        state.session?.listMind(query: searchQuery, category: selectedCategory)
    }
}
