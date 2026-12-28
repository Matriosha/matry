import FreefallClient
import FreefallCore
import SwiftUI
import UniformTypeIdentifiers

/// Menu-bar popover: ask, pick a mode, watch the steps. Width 360.
struct PopoverView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var mail = MailConnector.shared
    @ObservedObject private var notetaker = MeetingNotetaker.shared
    var openSettings: () -> Void = {}
    var openHistory: () -> Void = {}
    /// The tallest the box may be on the screen it opens on
    /// (`CommandBox.maxHeight`); nil for previews and `--shot` renders.
    var maximumHeight: CGFloat?
    @ViewState private var activityHeight: CGFloat = 0
    @ViewState private var isDropTargeted = false
    @FocusState var askFocused: Bool

    /// The controller for the popover or the floating window. AppKit places
    /// the popover from the view's size when the controller is attached, so
    /// the measured size is set first: a size that changed after placing
    /// pushed the box past the screen edge or under the menu bar (#854, #1007).
    func makeController() -> NSHostingController<PopoverView> {
        let host = NSHostingController(rootView: self)
        host.sizingOptions = [.preferredContentSize]
        host.view.setFrameSize(host.preferredContentSize)
        return host
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 12)

            if let note = state.brainNote, state.status != .connected {
                brainProblem(note)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }
            if let offer = state.modelOffer {
                modelOffer(offer)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }

            // Primary hero: Ask / Search bar right at the top
            askField
                .padding(.horizontal, 16)

            if let doc = state.attachedDocument {
                attachmentChip(doc)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
            } else if let err = state.attachmentError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(P.cutaway)
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(P.cutaway)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    Button("Dismiss") { state.attachmentError = nil }
                        .buttonStyle(LinkButton())
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
            }

            // Secondary hero: Most-used daily actions (Call Matry + Hold-to-Talk + 1-click Meet Notes)
            quickActions
                .padding(.horizontal, 16)
                .padding(.top, 10)

            if !notetaker.isRecording && notetaker.finishedNotes == nil && !state.call.isActive {
                Button {
                    notetaker.startNotes(title: "Meeting")
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "waveform.and.mic")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(P.canopy)
                        Text("Take local Meeting Notes (Google Meet / Zoom)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(P.ink2)
                        Spacer()
                        Text("Local")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(P.canopy)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color(nsColor: .windowBackgroundColor).opacity(0.45))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .stroke(P.hairline, lineWidth: 0.6)
                            )
                    )
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .help("Captures system audio + your mic locally, transcribes on-device, and lets you review before saving")
            }

            if let note = state.talkMovedNote ?? state.shortcutNote {
                shortcutNotice(note, dismissable: state.talkMovedNote != nil)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
            }
            if let note = state.updateNote {
                updateNotice(note)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
            }

            // Control style picker
            mode
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 14)

            if maximumHeight != nil {
                ScrollView {
                    activity.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { activityHeight = $0 }
                }
                .frame(idealHeight: activityHeight, maxHeight: activityHeight)
                .scrollBounceBehavior(.basedOnSize)
            } else {
                activity
            }

            Divider().overlay(P.hairline)
            footer
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
        .frame(width: 368)
        .frame(maxHeight: maximumHeight)
        .fixedSize(horizontal: false, vertical: true)
        .floatingSurface(RoundedRectangle(cornerRadius: Theme.Radius.popover, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.popover, style: .continuous)
                .stroke(P.canopy.opacity(isDropTargeted ? 0.9 : 0), lineWidth: 2)
                .allowsHitTesting(false)
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard let provider = providers.first else { return false }
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var droppedURL: URL?
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    droppedURL = url
                } else if let url = item as? URL {
                    droppedURL = url
                }
                if let droppedURL {
                    DispatchQueue.main.async { state.attachFile(url: droppedURL) }
                }
            }
            return true
        }
    }

    private var activity: some View {
        VStack(spacing: 0) {
            if notetaker.isRecording || !notetaker.statusNote.isEmpty || notetaker.finishedNotes != nil {
                Divider().overlay(P.hairline)
                meetingNotesCard.padding(.horizontal, 16).padding(.vertical, 12)
            }
            if mail.pendingDraft != nil {
                Divider().overlay(P.hairline)
                emailDraftCard.padding(.horizontal, 16).padding(.vertical, 12)
            }
            if let build = state.pendingBuild {
                Divider().overlay(P.hairline)
                buildChoiceCard(build).padding(.horizontal, 16).padding(.vertical, 12)
            }
            if state.isBuilding || !state.buildLogs.isEmpty {
                Divider().overlay(P.hairline)
                buildTerminalCard.padding(.horizontal, 16).padding(.vertical, 12)
            }
            if let a = state.answer {
                Divider().overlay(P.hairline)
                answerCard(a).padding(.horizontal, 16).padding(.vertical, 12)
            }
            if let t = state.current {
                Divider().overlay(P.hairline)
                now(t).padding(.horizontal, 16).padding(.vertical, 12)
            }
            // Hide Recent while actively running a task or displaying an answer on a call
            // so the popover stays compact, calm, and focused.
            if state.current == nil && !(state.call.isActive && state.answer != nil) {
                Divider().overlay(P.hairline)
                recent.padding(.horizontal, 16).padding(.vertical, 12)
            }
        }
    }

    var statusText: (String, Color) {
        switch state.status {
        case .off: return ("Not connected", P.ink3)
        case .connecting: return ("Connecting", P.hold)
        case .unreachable: return ("Not reachable", P.cutaway)
        case .connected:
            let s = state.menuBarActivity.displayLabel
            return s == .idle ? ("Ready", P.landed) : (s.word, s.dot)
        }
    }

    /// Why the brain is not there, in plain words, with a retry.
    func brainProblem(_ note: String) -> some View {
        let failed: Bool = { if case .unreachable = state.status { return true }; return false }()
        return HStack(alignment: .top, spacing: 8) {
            if failed {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(P.cutaway)
            } else {
                ProgressView().controlSize(.mini)
            }
            Text(note).font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            if failed { Button("Retry") { state.connect() }.buttonStyle(LinkButton()) }
        }
        .accessibilityElement(children: .combine)
    }

    /// The selected model cannot do real work (the Demo model, or no key):
    /// say so plainly and offer one click to a model that can.
    func modelOffer(_ offer: ModelChoice.Offer) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(P.hold)
                Text(offer.note).font(T.callout).foregroundStyle(P.ink).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 10) {
                Button(offer.title) { if !state.acceptModelOffer() { openSettings() } }.buttonStyle(PrimaryButton())
                if offer.provider != nil {
                    Button("Other models") { openSettings() }.buttonStyle(LinkButton())
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.surfaceSunken))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(P.hold.opacity(0.55), lineWidth: 1))
        .onAppear { if state.chatgptSignIn == .unchecked { state.checkChatGPTPlan() } }
    }

    /// What streams, and to whom, while connected.
    var sending: some View {
        HStack(spacing: 6) {
            Circle().fill(P.canopy).frame(width: 6, height: 6)
            Text(state.sendingText).font(T.callout).foregroundStyle(P.ink2).lineLimit(2)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    var header: some View {
        HStack(spacing: 10) {
            DropMark(size: 28, state: state.listening ? .listening : state.menuBarActivity.displayLabel)
            Text("Matry")
                .font(.system(.title3, weight: .semibold))
                .foregroundStyle(P.ink)
            Spacer()
            HStack(spacing: 5) {
                Circle().fill(statusText.1).frame(width: 6, height: 6)
                Text(statusText.0)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(statusText.1 == P.landed ? statusText.1 : P.ink2)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule().fill(statusText.1.opacity(0.12))
            )
            .accessibilityElement(children: .combine)
            Button(action: openSettings) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 12.5))
                    .foregroundStyle(P.ink2)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.primary.opacity(0.06)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
            .help("Open Settings")
        }
    }

    /// Safari-style Liquid Glass search & command bar.
    var askField: some View {
        let hasText = !state.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 8) {
            Button { state.listening ? state.stopListening() : state.startListening() } label: {
                ZStack {
                    if state.listening {
                        Circle().fill(P.canopy)
                    }
                    Image(systemName: state.listening ? "waveform" : "mic.fill")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(state.listening ? .white : P.ink2)
                }
                .frame(width: 28, height: 28)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.listening ? "Stop listening" : "Talk")
            .help("Dictate a request (or hold \(state.companion.talk.display))")

            TextField("Ask Matry anything...", text: $state.draft)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .foregroundStyle(P.ink)
                .focused($askFocused)
                .onSubmit { state.ask(state.draft) }

            Button { state.pickAttachment() } label: {
                Image(systemName: "paperclip")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(state.attachedDocument != nil ? P.canopy : P.ink2)
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Attach PDF or file")
            .help("Attach a PDF, text, markdown, CSV, JSON, or code file (or drag and drop it here)")

            if hasText {
                Button { state.ask(state.draft) } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(P.canopy)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Send")
                .transition(.scale.combined(with: .opacity))
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(P.ink3)
                    .padding(.trailing, 5)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 42)
        .safariSearchGlass(in: Capsule(), focused: askFocused)
        .animation(Theme.Motion.snappy, value: hasText)
        .animation(Theme.Motion.snappy, value: askFocused)
    }

    func attachmentChip(_ doc: AttachedDocument) -> some View {
        HStack(spacing: 7) {
            Image(systemName: doc.kind == .pdf ? "doc.richtext.fill" : "doc.text.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(P.canopy)
            VStack(alignment: .leading, spacing: 0) {
                Text(doc.name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(P.ink)
                    .lineLimit(1)
                Text(doc.detailLabel)
                    .font(.system(size: 10))
                    .foregroundStyle(P.ink2)
            }
            Spacer(minLength: 4)
            Button { state.clearAttachment() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(P.ink3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove attachment")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.68))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(P.canopy.opacity(0.35), lineWidth: 0.7)
                )
        )
    }

    /// Everyday quick actions:
    /// - Idle: prominent `Call Matry` + compact `Talk` card.
    /// - On Call: single calm bar with live caption, Mute, and End Call (no duplicate mic buttons).
    var quickActions: some View {
        let onCall = state.call.isActive
        let callColor = onCall ? Color.red : Color(red: 0.14, green: 0.68, blue: 0.42)
        return Group {
            if onCall {
                HStack(spacing: 9) {
                    Circle()
                        .fill(state.call.isMuted ? Color.orange : Color(red: 0.16, green: 0.72, blue: 0.44))
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(state.call.isMuted ? "Muted" : "On Call · \(state.call.badgeText)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(P.ink)
                        Text(state.call.caption.isEmpty ? "Listening..." : state.call.caption)
                            .font(.system(size: 10.5))
                            .foregroundStyle(P.ink2)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button {
                        state.call.toggleMute()
                    } label: {
                        Image(systemName: state.call.isMuted ? "mic.slash.fill" : "mic.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(state.call.isMuted ? .white : P.ink)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(state.call.isMuted ? Color.orange : Color.primary.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .help(state.call.isMuted ? "Unmute" : "Mute")

                    Button {
                        state.call.endCall(sayGoodbye: true)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "phone.down.fill")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("End")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(Capsule().fill(Color.red))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("End call")
                }
                .padding(.horizontal, 11)
                .frame(height: 44)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor).opacity(0.58))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(P.hairline, lineWidth: 0.7)
                        )
                )
            } else {
                HStack(spacing: 8) {
                    Button {
                        state.call.toggleCall()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "phone.fill")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(callColor))
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Call Matry")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(P.ink)
                                Text(state.call.hasDuplexKey ? "Gemini Live" : "Voice Call")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(P.ink2)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 44)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(callColor.opacity(0.12))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(callColor.opacity(0.32), lineWidth: 0.8)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Call Matry")

                    Button {
                        state.listening ? state.stopListening() : state.startListening()
                    } label: {
                        VStack(spacing: 3) {
                            HStack(spacing: 4) {
                                Image(systemName: state.listening ? "waveform" : "mic.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(state.listening ? "Listening" : "Talk")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(state.listening ? .white : P.ink)
                            Keycap(text: state.companion.talk.display)
                                .scaleEffect(0.88)
                        }
                        .frame(width: 98, height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(state.listening ? P.canopy : Color(nsColor: .windowBackgroundColor).opacity(0.55))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(P.hairline, lineWidth: 0.7)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Hold \(state.companion.talk.display) from any app")
                }
            }
        }
        .animation(Theme.Motion.snappy, value: onCall)
    }

    /// The talk shortcut, in words, right under the field (users asked for a
    /// shortcut that already existed), plus the instant commands.
    var talkHint: some View {
        HStack(spacing: 6) {
            Text("Hold").font(T.caption).foregroundStyle(P.ink2)
            Keycap(text: state.companion.talk.display)
            Text("to talk from any app").font(T.caption).foregroundStyle(P.ink2)
            Spacer(minLength: 4)
            Text("Instant: \u{201C}scroll down\u{201D}").font(T.caption).foregroundStyle(P.ink3).lineLimit(1)
                .help("Instant commands need no model: " + Freefall.instantExamples.joined(separator: ", "))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Talk shortcut: hold \(state.companion.talk.words), from any app")
    }

    /// Under the talk hint: the shortcut was changed for this Mac, or the
    /// chosen one is held by macOS or another app (also in Settings > Shortcuts).
    func shortcutNotice(_ note: String, dismissable: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "keyboard").font(.system(size: 10)).foregroundStyle(P.hold)
            Text(note).font(T.caption).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if dismissable {
                Button("OK") { state.talkMovedNote = nil }.buttonStyle(LinkButton())
            } else {
                Button("Change") { openSettings() }.buttonStyle(LinkButton())
            }
        }
    }

    /// The opt-in daily check found a newer release: it only tells, the user downloads.
    func updateNotice(_ note: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "arrow.down.circle").font(.system(size: 10)).foregroundStyle(P.sky)
            Text(note).font(T.caption).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Download…") { state.openUpdate() }.buttonStyle(LinkButton())
            Button("Later") { state.updateNote = nil }.buttonStyle(LinkButton())
        }
        .accessibilityElement(children: .contain)
    }

    /// Live Call: Gemini Live duplex (when key is set) or Keyless Call Mode (ChatGPT Plan / Local).
    var liveToggle: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(state.call.isActive || state.live ? Color(red: 0.20, green: 0.82, blue: 0.52) : P.ink3)
                .frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 1) {
                Text(state.call.isActive ? state.call.badgeText : "Live Call").font(T.label).foregroundStyle(P.ink)
                Text(state.call.isActive
                     ? (state.call.caption.isEmpty ? "Listening..." : state.call.caption)
                     : (state.call.hasDuplexKey ? "Gemini Live voice call" : "Talk live with your ChatGPT plan"))
                    .font(T.caption).foregroundStyle(P.ink2).lineLimit(1)
            }
            Spacer()
            Button {
                state.call.toggleCall()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: state.call.isActive ? "phone.down.fill" : "phone.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(state.call.isActive ? "End" : "Call")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(
                    Capsule().fill(
                        state.call.isActive
                            ? Color.red
                            : Color(red: 0.16, green: 0.72, blue: 0.44)
                    )
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.call.isActive ? "End call" : "Call Matry")
        }
    }

    var mode: some View {
        let isOther = state.mode == .dryRun || state.mode == .guide
        let otherLabel = state.mode == .dryRun ? "Preview" : (state.mode == .guide ? "Guide" : "More")
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                // Primary 2-mode pill: Background (Quiet) & Drive
                HStack(spacing: 2) {
                    primaryModeButton(mode: .background, title: "Background", icon: "eye.slash")
                    primaryModeButton(mode: .drive, title: "Drive", icon: "cursorarrow.rays", disabled: !state.driveConsent)
                }
                .padding(3)
                .background(
                    Capsule()
                        .fill(Color.primary.opacity(0.06))
                        .overlay(Capsule().stroke(P.hairline, lineWidth: 0.6))
                )

                // Compact menu for less-frequent modes (Dry-run & Guide)
                Menu {
                    Button {
                        state.mode = .dryRun
                    } label: {
                        Label("Preview (Dry-run) — plans without clicking", systemImage: state.mode == .dryRun ? "checkmark" : "eye")
                    }
                    Button {
                        state.mode = .guide
                    } label: {
                        Label("Guide — points & shows where to click", systemImage: state.mode == .guide ? "checkmark" : "hand.point.up.left")
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(otherLabel)
                            .font(.system(size: 11.5, weight: .semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(isOther ? .white : P.ink2)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(
                        Capsule()
                            .fill(isOther ? P.canopy : Color(nsColor: .windowBackgroundColor).opacity(0.55))
                            .overlay(Capsule().stroke(isOther ? Color.clear : P.hairline, lineWidth: 0.6))
                    )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More control modes: Preview (Dry-run) & Guide")
            }

            Text(BrainLaunch.provider(named: state.provider).scripted && state.mode != .guide
                 ? "The Demo model always runs as a dry run (or Guide): it plans and clicks nothing."
                 : state.mode.note)
                .font(.system(size: 11))
                .foregroundStyle(P.ink2)
                .lineLimit(1)
                .animation(Theme.Motion.snappy, value: state.mode)
        }
    }

    private func primaryModeButton(mode target: InputMode, title: String, icon: String, disabled: Bool = false) -> some View {
        let selected = state.mode == target
        return Button {
            state.mode = target
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(selected ? .white : (disabled ? P.ink3 : P.ink))
            .frame(maxWidth: .infinity)
            .frame(height: 26)
            .background(
                Group {
                    if selected {
                        Capsule()
                            .fill(target == .drive ? Color(red: 0.20, green: 0.66, blue: 1.00) : P.canopy)
                    }
                }
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .animation(Theme.Motion.snappy, value: state.mode)
    }

    /// Live local Meeting Notetaker card (dual system audio + mic -> summary -> Super Mind).
    var meetingNotesCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Circle()
                    .fill(notetaker.isRecording ? Color.red : P.landed)
                    .frame(width: 7, height: 7)
                Text(notetaker.isRecording
                     ? "Meeting Notes · \(MeetingNotetaker.formatDuration(notetaker.elapsedSeconds))"
                     : "Meeting Notes")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(P.ink)
                Spacer()
                if !notetaker.isRecording {
                    Button("Dismiss") { notetaker.dismissNotes() }
                        .buttonStyle(LinkButton())
                }
            }

            if notetaker.isRecording {
                Text(notetaker.includeMic ? "System audio + microphone" : "System audio only")
                    .font(.system(size: 10.5))
                    .foregroundStyle(P.ink2)
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(notetaker.liveLines.suffix(6)) { line in
                            Text("[\(line.speaker)] \(line.text)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(line.speaker == "You" ? P.canopy : P.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if !notetaker.partialMeeting.isEmpty {
                            Text("[Meeting] \(notetaker.partialMeeting)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(P.ink2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if !notetaker.partialYou.isEmpty {
                            Text("[You] \(notetaker.partialYou)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(P.canopy.opacity(0.8))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(7)
                }
                .frame(maxHeight: 92)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
                if !notetaker.statusNote.isEmpty {
                    Text(notetaker.statusNote)
                        .font(.system(size: 10))
                        .foregroundStyle(P.ink3)
                }
                Button("Stop & Summarize") {
                    state.stopMeetingNotes()
                }
                .buttonStyle(PrimaryButton())
            } else if let notes = notetaker.finishedNotes {
                ScrollView {
                    Text(notes.summary)
                        .font(.system(size: 11.5))
                        .foregroundStyle(P.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 110)
                if !notetaker.statusNote.isEmpty {
                    Text(notetaker.statusNote)
                        .font(.system(size: 10))
                        .foregroundStyle(P.landed)
                }
                HStack(spacing: 8) {
                    Button("Save summary") {
                        state.session?.saveMind(body: notes.summary, category: "summary", title: notes.title, source: "meeting")
                    }
                    .disabled(state.session?.canAccessMind != true)
                    Button("Copy all") {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString("\(notes.title)\n\nSUMMARY:\n\(notes.summary)\n\nTRANSCRIPT:\n\(notes.transcript)", forType: .string)
                    }
                    .buttonStyle(SecondaryButton())
                    Button("Email Recap") {
                        mail.pendingDraft = MailConnector.PendingEmailDraft(to: "", subject: "\(notes.title) — Summary & Notes", body: notes.summary)
                    }
                    .buttonStyle(SecondaryButton())
                }
            } else {
                Text(notetaker.statusNote)
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.68))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .stroke(P.canopy.opacity(0.4), lineWidth: 0.8)
                )
        )
    }

    /// Safe review card before sending any email through the Mail/Gmail connector.
    var emailDraftCard: some View {
        let draftBinding = Binding<MailConnector.PendingEmailDraft>(
            get: { mail.pendingDraft ?? MailConnector.PendingEmailDraft(to: "", subject: "", body: "") },
            set: { mail.pendingDraft = $0 }
        )
        return VStack(alignment: .leading, spacing: 7) {
            SectionHeader(
                text: "Email draft · Confirm before sending",
                trailing: AnyView(Button("Cancel") { mail.pendingDraft = nil }.buttonStyle(LinkButton()))
            )
            TextField("To (email address)", text: draftBinding.to)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5))
            TextField("Subject", text: draftBinding.subject)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5))
            TextField("Message", text: draftBinding.body, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5))
                .lineLimit(2...4)
            HStack(spacing: 8) {
                Button("Send with Apple Mail") {
                    guard UserGesture.valid, let draft = mail.pendingDraft else { return }
                    mail.pendingDraft = nil
                    mail.sendApprovedDraft(draft) { _, msg in state.showAnswer(msg) }
                }
                .disabled(!mail.allowSend)
                .buttonStyle(PrimaryButton())
                Button("Open in Mail") {
                    guard UserGesture.valid, let d = mail.pendingDraft else { return }
                    mail.saveDraftInMail(d) { _, msg in state.showAnswer(msg) }
                }
                .buttonStyle(SecondaryButton())
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.68))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .stroke(P.canopy.opacity(0.45), lineWidth: 1)
                )
        )
    }

    /// Live sandboxed terminal card showing phase, npm/go/python logs, verify & security gates.
    var buildTerminalCard: some View {
        let phaseLabel: String = {
            switch state.buildPhase {
            case "planning": return "Planning"
            case "coding": return "Coding"
            case "installing": return "Installing"
            case "verifying": return "Verifying"
            case "fixing": return "Auto-fixing"
            case "live": return "Live"
            case "error": return "Needs fix"
            case "cancelled": return "Stopped"
            default: return state.isBuilding ? "Running" : "Ready"
            }
        }()
        let phaseColor: Color = {
            if state.buildPhase == "error" { return Color.red }
            if state.buildPhase == "fixing" || state.isBuilding { return Color.orange }
            return Color(red: 0.16, green: 0.72, blue: 0.44)
        }()
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(phaseColor)
                    .frame(width: 7, height: 7)
                Text(state.activeProjectName.isEmpty
                     ? "Sandbox · \(phaseLabel)"
                     : "\(state.activeProjectName) · \(phaseLabel)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(P.ink)
                    .lineLimit(1)
                Spacer()
                if state.isBuilding {
                    Button("Stop") { state.cancelActiveBuild() }
                        .buttonStyle(LinkButton())
                } else {
                    Button("Clear") { state.buildLogs.removeAll() }
                        .buttonStyle(LinkButton())
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(state.buildLogs.suffix(12)) { line in
                        Text(line.text)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(
                                line.kind == "error" ? Color.red :
                                line.kind == "cmd" ? Color(red: 0.38, green: 0.74, blue: 1.0) :
                                line.kind == "done" || line.kind == "info" ? Color(red: 0.30, green: 0.85, blue: 0.55) :
                                Color.white.opacity(0.86)
                            )
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
                .padding(8)
            }
            .frame(maxHeight: 112)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.black.opacity(0.76))
            )
            HStack(spacing: 8) {
                Button("Terminal") { state.openProjectTerminal() }
                    .buttonStyle(SecondaryButton())
                if !state.isBuilding && !state.activeProjectName.isEmpty {
                    Button("Undo") { state.undoLastBuildChange() }
                        .buttonStyle(SecondaryButton())
                }
                if state.lastPreviewURL != nil {
                    Button("Preview") { state.openPreview() }
                        .buttonStyle(PrimaryButton())
                }
                Spacer()
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.68))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .stroke(P.hairline, lineWidth: 0.7)
                )
        )
    }

    /// Choice card shown when coding IDEs (Antigravity, Cursor, VS Code, Xcode) are detected.
    func buildChoiceCard(_ choice: AppState.PendingBuildChoice) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(
                text: "How should I build this?",
                trailing: AnyView(Button("Cancel") { state.cancelPendingBuild() }.buttonStyle(LinkButton()))
            )
            Text("I found \(choice.ides.map(\.name).joined(separator: ", ")) on your Mac. Open the project there, or let me write the code directly inside MatryProjects?")
                .font(T.callout)
                .foregroundStyle(P.ink)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 6) {
                ForEach(choice.ides.prefix(3)) { ide in
                    Button {
                        state.chooseBuildIDE(ide)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.up.forward.app.fill")
                                .font(.system(size: 11.5))
                            Text("Open in \(ide.name)")
                                .font(.system(size: 12, weight: .semibold))
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(PrimaryButton())
                }
                Button {
                    state.chooseBuildDirect()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11.5))
                        Text("Write it directly & preview in Safari")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .buttonStyle(SecondaryButton())
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.68))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .stroke(P.canopy.opacity(0.45), lineWidth: 1)
                )
        )
    }

    /// The latest answer in words: copy it, or type it into the field you were in.
    func answerCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(text: state.answerIsProblem ? "What happened" : "Answer",
                          trailing: AnyView(Button("Dismiss") { state.answer = nil }.buttonStyle(LinkButton())))
            Text(text).font(T.body).foregroundStyle(P.ink).lineLimit(6).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                Button("Copy") { state.copyAnswer() }.buttonStyle(SecondaryButton())
                if let urlStr = state.lastPreviewURL, !state.answerIsProblem, let url = URL(string: urlStr) {
                    Button("Open Preview") { NSWorkspace.shared.open(url) }.buttonStyle(PrimaryButton())
                } else if !state.answerIsProblem {  // an error is for reading, never for typing into an app
                    Button("Insert") { state.insertAnswer() }.buttonStyle(SecondaryButton())
                        .help("Types the answer into the field you were in, through the safety checks, in the current mode.")
                } else {
                    Button("Copy a report") { state.copyReport() }.buttonStyle(SecondaryButton())
                        .help(DiagnosticReport.contents)
                }
                Spacer()
                if let note = state.answerNote { Text(note).font(T.caption).foregroundStyle(P.ink2) }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.68))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(P.hairline, lineWidth: 0.7))
        )
    }

    func now(_ t: TaskRecord) -> some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(text: "Now")
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(t.title).font(T.headline).foregroundStyle(P.ink).lineLimit(1)
                        Spacer()
                        Text(elapsed(t.duration)).font(T.mono.monospacedDigit()).foregroundStyle(P.ink2)
                        Button { state.stop() } label: {
                            HStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: 1.5).fill(P.cutaway).frame(width: 7, height: 7)
                                Text("Stop").font(T.label).foregroundStyle(P.ink)
                            }
                            .padding(.horizontal, 7).frame(height: 22)
                            .background(Capsule().fill(P.surface))
                            .overlay(Capsule().stroke(P.hairlineStrong, lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Stop task")
                    }
                    .padding(.bottom, 8)
                    ZStack(alignment: .topLeading) {
                        Rectangle().fill(P.hairlineStrong).frame(width: 1).padding(.leading, 7.5).padding(.vertical, 8)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(t.steps) { s in
                                stepRow(s, time: ctx.date.timeIntervalSinceReferenceDate)
                                    .transition(.move(edge: .top).combined(with: .opacity))
                            }
                        }
                    }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor).opacity(0.68))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(P.hairline, lineWidth: 0.7))
                )
                .animation(Theme.Motion.soft, value: t.steps)
            }
        }
    }

    func stepRow(_ s: Step, time: Double) -> some View {
        HStack(spacing: 8) {
            StepGlyph(status: s.status, time: time).background(Circle().fill(P.surfaceSunken))
            Text(s.text).font(s.status == .active || s.status == .waiting ? T.headline : T.body)
                .foregroundStyle(s.status == .todo ? P.ink3 : P.ink).lineLimit(1)
            Spacer()
            if s.status == .waiting {
                Text("in \(state.countdown) s").font(T.mono).foregroundStyle(P.hold)
            } else if s.totalMs > 0 {
                Text(String(format: "%.1f s", s.totalMs / 1000)).font(T.mono.monospacedDigit()).foregroundStyle(P.ink3)
            }
        }
        .frame(height: 24)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(s.status.rawValue), \(String(format: "%.1f", s.totalMs / 1000)) seconds")
    }

    var recent: some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionHeader(text: "Recent", trailing: AnyView(Button("See all", action: openHistory).buttonStyle(LinkButton())))
            if state.recent.isEmpty {
                Text("No tasks yet. Ask or call Matry above.")
                    .font(T.callout)
                    .foregroundStyle(P.ink2)
                    .frame(height: 28)
            }
            ForEach(state.recent) { t in
                HStack(spacing: 9) {
                    StepGlyph(status: t.landed ? .done : .failed)
                    Text(t.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(P.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Text(formatDuration(t.duration))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(P.ink3)
                    Text(ago(t.started))
                        .font(.system(size: 10.5))
                        .foregroundStyle(P.ink3)
                        .frame(width: 30, alignment: .trailing)
                }
                .padding(.horizontal, 9)
                .frame(height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor).opacity(0.55))
                )
                .accessibilityElement(children: .combine)
            }
        }
    }

    var footer: some View {
        HStack(spacing: 14) {
            Button(action: openHistory) {
                Label("History", systemImage: "clock")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(LinkButton())

            Button(action: openSettings) {
                Label("Settings", systemImage: "gearshape")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(LinkButton())

            Spacer()

            if state.status == .connected {
                Image(systemName: "lock.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(P.ink3)
                    .help(state.sendingText)
                    .accessibilityLabel(state.sendingText)
            }

            Button("Quit") { NSApp.terminate(nil) }
                .font(.system(size: 11.5, weight: .medium))
                .buttonStyle(LinkButton())
        }
    }

    func elapsed(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }

    func ago(_ d: Date) -> String {
        let s = Date().timeIntervalSince(d)
        if s < 3600 { return "\(max(1, Int(s / 60))) m" }
        if s < 86400 { return "\(Int(s / 3600)) h" }
        let f = DateFormatter()
        f.dateFormat = "EEE"
        return f.string(from: d)
    }
}
