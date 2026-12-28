import AppKit
import FreefallClient
import FreefallCore
import SwiftUI

/// Draggable floating Liquid Glass Call Pill shown while a Matry Live Call is active.
final class LiveCallWindowController {
    private var panel: NSPanel?

    func show(state: AppState) {
        if let panel {
            panel.orderFrontRegardless()
            return
        }
        let width: CGFloat = 392
        let height: CGFloat = 78
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let origin = NSPoint(
            x: screen.midX - width / 2,
            y: screen.maxY - height - 28
        )
        let p = NSPanel(
            contentRect: NSRect(origin: origin, size: NSSize(width: width, height: height)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.isMovableByWindowBackground = true
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.sharingType = .none

        let host = NSHostingView(rootView: LiveCallPillView(state: state, call: state.call))
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        p.contentView = host
        p.orderFrontRegardless()
        self.panel = p
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

struct LiveCallPillView: View {
    @ObservedObject var state: AppState
    @ObservedObject var call: LiveCallController

    private var accentColor: Color {
        switch call.phase {
        case .listening: return Color(red: 0.22, green: 0.72, blue: 1.00)
        case .speaking: return Color(red: 0.20, green: 0.82, blue: 0.52)
        case .working: return Color(red: 1.00, green: 0.65, blue: 0.16)
        case .thinking: return Color(red: 0.55, green: 0.45, blue: 1.00)
        case .idle: return Theme.Palette.ink3
        }
    }

    private var phaseLabel: String {
        if call.isMuted { return "Muted" }
        switch call.phase {
        case .listening: return "Listening"
        case .speaking: return "Speaking"
        case .working: return "Working"
        case .thinking: return "Thinking"
        case .idle: return "Ready"
        }
    }

    var body: some View {
        HStack(spacing: 11) {
            // Animated Matry face orb
            ZStack {
                Circle()
                    .fill(accentColor.opacity(0.18 + call.audioLevel * 0.25))
                    .frame(width: 44, height: 44)
                    .scaleEffect(1.0 + CGFloat(call.audioLevel) * 0.16)
                    .animation(.easeOut(duration: 0.12), value: call.audioLevel)

                Circle()
                    .strokeBorder(accentColor.opacity(0.75), lineWidth: 1.8)
                    .frame(width: 42, height: 42)

                MatryFaceView(
                    state: buddyState,
                    micLevel: call.audioLevel,
                    time: Date().timeIntervalSinceReferenceDate
                )
                .frame(width: 28, height: 28)
            }

            // Status & live caption
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(phaseLabel)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.Palette.ink)
                    Text(call.badgeText)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(accentColor.opacity(0.14)))
                }
                Text(call.caption.isEmpty ? "Listening..." : call.caption)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.Palette.ink2)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Live Background <-> Drive switcher
            Button {
                let next: InputMode = state.mode == .drive ? .background : .drive
                if next == .drive && !state.driveConsent {
                    call.speak("Please turn on Drive permission in Matry Settings first.")
                    return
                }
                state.mode = next
                state.session?.setMode(next)
                call.caption = next == .drive ? "Drive mode" : "Background mode"
            } label: {
                Text(state.mode == .drive ? "Drive" : "BG")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(state.mode == .drive ? .white : Theme.Palette.ink)
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .background(
                        Capsule().fill(
                            state.mode == .drive
                                ? Color(red: 0.22, green: 0.72, blue: 1.00)
                                : Theme.Palette.ink.opacity(0.08)
                        )
                    )
            }
            .buttonStyle(.plain)
            .help(state.mode == .drive ? "Acting visibly (click for Background)" : "Working quietly (click for Drive)")

            // Mute button
            Button {
                call.toggleMute()
            } label: {
                Image(systemName: call.isMuted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(call.isMuted ? .white : Theme.Palette.ink)
                    .frame(width: 30, height: 30)
                    .background(
                        Circle().fill(
                            call.isMuted ? Color.orange : Theme.Palette.ink.opacity(0.08)
                        )
                    )
            }
            .buttonStyle(.plain)
            .help(call.isMuted ? "Unmute" : "Mute")

            // Hang up button
            Button {
                call.endCall(sayGoodbye: true)
            } label: {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.red))
            }
            .buttonStyle(.plain)
            .help("End call")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: 384, height: 66)
        .nativeGlass(in: Capsule())
        .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
        .padding(4)
    }

    private var buddyState: BuddyState {
        if call.isMuted { return .paused }
        switch call.phase {
        case .listening: return .listening
        case .thinking: return .thinking
        case .working: return .working
        case .speaking: return .listening
        case .idle: return .idle
        }
    }
}
