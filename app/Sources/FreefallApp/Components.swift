import FreefallClient
import FreefallCore
import SwiftUI

typealias P = Theme.Palette
typealias T = Theme.Typography

/// Interactive animated Matry face mark. Runs on a single GPU Canvas for
/// silky-smooth 120 fps motion; hover or tap to make it wink.
struct DropMark: View {
    var size: CGFloat = 24
    var state: BuddyState = .idle
    @ViewState private var hovered = false
    @ViewState private var wink = false

    var body: some View {
        TimelineView(.animation(paused: Theme.Motion.reduce)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let floatY = Theme.Motion.reduce ? 0 : sin(t * 1.9) * (size >= 30 ? 1.5 : 0.65)
            MatryFaceView(state: state, size: size, time: t, wink: hovered || wink)
                .offset(y: floatY)
        }
        .frame(width: size, height: size)
        .scaleEffect(wink ? 1.12 : (hovered ? 1.07 : 1.0))
        .animation(Theme.Motion.pop, value: hovered)
        .animation(Theme.Motion.pop, value: wink)
        .onHover { hovered = $0 }
        .onTapGesture {
            wink = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { wink = false }
        }
        .accessibilityHidden(true)
    }
}

struct Keycap: View {
    let text: String
    var lit = false
    var body: some View {
        Text(text)
            .font(T.mono)
            .foregroundStyle(P.ink2)
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(P.surface.opacity(0.75)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(lit ? P.canopy : P.hairlineStrong, lineWidth: lit ? 1.5 : 0.5))
            .shadow(color: .black.opacity(0.06), radius: 1, y: 1)
    }
}

/// Dry-run | Background | Drive | Guide, styled as a macOS 27 Liquid Glass capsule control.
struct ModeSegments: View {
    @Binding var mode: InputMode
    var driveAllowed: Bool
    var body: some View {
        HStack(spacing: 2) {
            ForEach(InputMode.allCases, id: \.self) { m in
                let disabled = m == .drive && !driveAllowed
                Button { if !disabled { mode = m } } label: {
                    Text(m.title)
                        .font(.system(size: 12, weight: mode == m ? .semibold : .medium))
                        .foregroundStyle(disabled ? P.ink3 : (mode == m ? P.ink : P.ink2))
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .background {
                            if mode == m {
                                Capsule()
                                    .fill(P.surface)
                                    .overlay(
                                        Capsule().strokeBorder(
                                            LinearGradient(colors: [P.specularTop, P.hairline], startPoint: .top, endPoint: .bottom),
                                            lineWidth: 0.75
                                        )
                                    )
                                    .shadow(color: .black.opacity(0.10), radius: 4, y: 1.5)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(disabled ? "Turn on Allow Drive mode in Settings first" : m.note)
                .accessibilityLabel(m.title)
                .accessibilityAddTraits(mode == m ? .isSelected : [])
            }
        }
        .padding(3)
        .nativeGlass(in: Capsule())
        .animation(Theme.Motion.snappy, value: mode)
    }
}

extension InputMode {
    var title: String {
        switch self {
        case .dryRun: return "Dry-run"
        case .background: return "Background"
        case .drive: return "Drive"
        case .guide: return "Guide"
        }
    }
    var note: String {
        switch self {
        case .dryRun: return "Shows what it would do. Nothing is clicked."
        case .background: return "Acts in your apps while you keep working. Your pointer stays put."
        case .drive: return "Uses your real mouse and keyboard. Move to take over."
        case .guide: return "Explains, points and draws. You do the clicking; it never acts."
        }
    }
}

/// 16 pt status glyph for a step or task.
struct StepGlyph: View {
    let status: Step.Status
    var time: Double = 0
    var body: some View {
        ZStack {
            switch status {
            case .done:
                Circle().fill(P.canopySoft)
                Image(systemName: "checkmark").font(.system(size: 7.5, weight: .bold)).foregroundStyle(P.canopy)
            case .active:
                Circle().fill(P.canopySoft)
                Circle().fill(P.canopy).frame(width: 6, height: 6)
                    .opacity(Theme.Motion.reduce ? 1 : 0.5 + 0.5 * cos(time * 4))
            case .waiting:
                Circle().stroke(P.hold, lineWidth: 2).padding(2)
            case .todo:
                Circle().stroke(P.ink3, lineWidth: 1).padding(1.5)
            case .failed:
                Circle().fill(P.cutaway.opacity(0.14))
                Image(systemName: "xmark").font(.system(size: 7, weight: .bold)).foregroundStyle(P.cutaway)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}

struct SectionHeader: View {
    let text: String
    var trailing: AnyView? = nil
    var body: some View {
        HStack {
            Text(text).font(T.caption).foregroundStyle(P.ink3)
            Spacer()
            trailing
        }
    }
}

struct PrimaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 28)
            .background(
                Capsule()
                    .fill(LinearGradient(colors: [P.canopyHi, configuration.isPressed ? P.canopyDeep : P.canopy], startPoint: .top, endPoint: .bottom))
                    .overlay(
                        Capsule().strokeBorder(
                            LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom),
                            lineWidth: 0.75
                        )
                    )
            )
            .shadow(color: P.canopy.opacity(0.32), radius: 6, y: 2)
    }
}

struct SecondaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.subheadline, weight: .medium))
            .foregroundStyle(P.ink)
            .padding(.horizontal, 14)
            .frame(height: 28)
            .nativeGlass(in: Capsule(), interactive: true)
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
}

struct LinkButton: ButtonStyle {
    var color: Color = P.ink2
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(T.callout).foregroundStyle(color).opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// macOS 27-style glass pill switch, tinted with the system accent in every window state.
struct CanopySwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer()
            Button { configuration.isOn.toggle() } label: {
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(configuration.isOn ? P.canopy : P.ink.opacity(0.14))
                        .overlay(Capsule().strokeBorder(P.hairline, lineWidth: 0.5))
                        .frame(width: 36, height: 20)
                    Capsule()
                        .fill(.white)
                        .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                        .frame(width: 21, height: 16)
                        .padding(2)
                }
                .animation(Theme.Motion.snappy, value: configuration.isOn)
            }
            .buttonStyle(.plain)
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}

struct FormHeader: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(T.caption).foregroundStyle(P.ink3) }
}

func formatDuration(_ s: Double) -> String {
    if s < 10 { return String(format: "%.1f s", s) }
    if s < 60 { return String(format: "%.0f s", s) }
    if s < 3600 { return String(format: "%.0f min", s / 60) }
    return String(format: "%.0f h", s / 3600)
}
