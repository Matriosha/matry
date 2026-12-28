import AppKit
import SwiftUI

/// The Drop: a circle (r 9, centre 16,16 in a 28 pt box) with a tangent point
/// at (3, 3), which is the hotspot.
public struct DropShape: Shape {
    public init() {}
    public func path(in rect: CGRect) -> Path {
        let k = rect.width / 28
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        var path = Path()
        path.move(to: p(3, 3))
        path.addLine(to: p(18.43, 7.34))
        let c = p(16, 16)
        let a0 = atan2(7.34 - 16, 18.43 - 16)
        let a1 = atan2(18.43 - 16, 7.34 - 16)
        path.addArc(center: c, radius: 9 * k, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// Inner glyph: pause bars, check or "!".
struct BuddyGlyph: View {
    let state: BuddyState
    var body: some View {
        Group {
            switch state {
            case .paused, .waiting:
                HStack(spacing: 2.2) {
                    RoundedRectangle(cornerRadius: 0.8).frame(width: 2.2, height: 7)
                    RoundedRectangle(cornerRadius: 0.8).frame(width: 2.2, height: 7)
                }
            case .error:
                Text("!").font(.system(size: 10, weight: .heavy))
            case .done:
                Image(systemName: "checkmark").font(.system(size: 7.5, weight: .heavy))
            default:
                EmptyView()
            }
        }
        .foregroundStyle(.white)
        .position(x: 16, y: 16)
        .transition(.scale.combined(with: .opacity))
    }
}

/// Market-ready, iconic, unisex "Matry" brand mark & animated face:
/// A smooth, sculptural rounded-"M" silhouette whose twin arches read as both
/// the letter "M" (for Matry) and a warm, friendly companion face.
/// Rendered on a single GPU Canvas for silky-smooth 120 fps motion.
public struct MatryFaceView: View {
    public let state: BuddyState
    public var size: CGFloat = 28
    public var micLevel: Double = 0
    public var time: Double = 0
    public var wink: Bool = false

    public init(state: BuddyState = .idle, size: CGFloat = 28, micLevel: Double = 0, time: Double = 0, wink: Bool = false) {
        self.state = state
        self.size = size
        self.micLevel = micLevel
        self.time = time
        self.wink = wink
    }

    /// Clean, trustworthy Apple-grade unisex gradient per state.
    private var bodyColors: [Color] {
        switch state {
        case .waiting, .paused:
            return [Color(red: 1.0, green: 0.96, blue: 0.88), Color(red: 0.97, green: 0.80, blue: 0.48)]
        case .error:
            return [Color(red: 1.0, green: 0.91, blue: 0.91), Color(red: 0.94, green: 0.62, blue: 0.64)]
        case .done:
            return [Color(red: 0.88, green: 0.98, blue: 0.93), Color(red: 0.46, green: 0.86, blue: 0.68)]
        case .thinking:
            return [Color(red: 0.92, green: 0.93, blue: 1.0), Color(red: 0.66, green: 0.70, blue: 0.98)]
        case .listening:
            return [Color(red: 0.88, green: 0.95, blue: 1.0), Color(red: 0.46, green: 0.76, blue: 0.99)]
        default:
            // Clean frosted pearl-white -> cool soft sky-slate (timeless & market-ready).
            return [Color(red: 0.98, green: 0.985, blue: 1.0), Color(red: 0.78, green: 0.84, blue: 0.93)]
        }
    }

    private var accent: Color {
        switch state {
        case .waiting, .paused: return Color(red: 0.94, green: 0.62, blue: 0.08)
        case .error: return Color(red: 0.90, green: 0.28, blue: 0.34)
        case .done: return Color(red: 0.14, green: 0.74, blue: 0.48)
        case .thinking: return Color(red: 0.34, green: 0.40, blue: 0.94)
        case .listening: return Color(red: 0.0, green: 0.50, blue: 1.0)
        default: return Color(red: 0.08, green: 0.48, blue: 0.96)
        }
    }

    /// Plump, sculptural rounded-"M" head silhouette (unique to Matry!).
    private func matryHeadPath(cx: CGFloat, cy: CGFloat, u: CGFloat, archLift: CGFloat = 0) -> Path {
        let w: CGFloat = 11.2 * u
        let topY = cy - 9.2 * u - archLift
        let valleyY = cy - 5.4 * u - archLift * 0.35
        let botY = cy + 9.2 * u
        var p = Path()
        // Start at top-center valley of the "M"
        p.move(to: CGPoint(x: cx, y: valleyY))
        // Right peak arch
        p.addCurve(
            to: CGPoint(x: cx + w, y: cy + 1.0 * u),
            control1: CGPoint(x: cx + 2.8 * u, y: topY - 1.6 * u),
            control2: CGPoint(x: cx + w, y: topY - 0.8 * u)
        )
        // Right lower cheek -> chin
        p.addCurve(
            to: CGPoint(x: cx, y: botY),
            control1: CGPoint(x: cx + w, y: botY - 0.8 * u),
            control2: CGPoint(x: cx + 5.8 * u, y: botY)
        )
        // Chin -> left lower cheek
        p.addCurve(
            to: CGPoint(x: cx - w, y: cy + 1.0 * u),
            control1: CGPoint(x: cx - 5.8 * u, y: botY),
            control2: CGPoint(x: cx - w, y: botY - 0.8 * u)
        )
        // Left peak arch back to valley
        p.addCurve(
            to: CGPoint(x: cx, y: valleyY),
            control1: CGPoint(x: cx - w, y: topY - 0.8 * u),
            control2: CGPoint(x: cx - 2.8 * u, y: topY - 1.6 * u)
        )
        p.closeSubpath()
        return p
    }

    /// Smooth organic blink factor (1 = open, 0.14 = closed).
    private func blinkFactor(_ t: Double) -> CGFloat {
        let period = 3.8
        let phase = t.truncatingRemainder(dividingBy: period)
        if phase > 3.56 && phase < 3.78 {
            let x = (phase - 3.56) / 0.22
            let dip = sin(x * .pi)
            return CGFloat(1.0 - 0.86 * dip * dip)
        }
        return 1.0
    }

    /// Smooth, natural gaze offset.
    private func gaze(_ t: Double, u: CGFloat) -> CGPoint {
        switch state {
        case .thinking:
            return CGPoint(x: sin(t * 2.0) * 1.8 * u, y: -0.9 * u + cos(t * 1.3) * 0.3 * u)
        case .listening:
            return CGPoint(x: sin(t * 1.3) * 0.35 * u, y: -0.25 * u)
        case .working:
            return CGPoint(x: sin(t * 3.1) * 0.9 * u, y: 0.2 * u)
        case .idle:
            return CGPoint(x: sin(t * 0.7) * 0.65 * u, y: cos(t * 0.5) * 0.2 * u)
        default:
            return .zero
        }
    }

    public var body: some View {
        let s = size
        let u = s / 28
        let colors = bodyColors
        let acc = accent
        let currentState = state
        let currentMic = micLevel
        let t = time
        let isWink = wink

        Canvas(opaque: false, colorMode: .linear, rendersAsynchronously: false) { gc, sz in
            let w = sz.width
            let h = sz.height
            let cx = w / 2
            let cy = h / 2 + 0.4 * u

            // Subtle breathing arch lift when listening/happy.
            let archLift: CGFloat = (currentState == .listening)
                ? CGFloat(0.6 + min(1.0, currentMic * 1.8)) * u
                : (currentState == .done ? CGFloat(0.5 + 0.3 * abs(sin(t * 4.5))) * u : 0)

            let headPath = matryHeadPath(cx: cx, cy: cy, u: u, archLift: archLift)

            // 1. Soft ambient tint halo under the mark.
            let haloR = 12.2 * u
            gc.fill(
                Path(ellipseIn: CGRect(x: cx - haloR, y: cy - haloR * 0.85, width: haloR * 2, height: haloR * 1.7)),
                with: .radialGradient(
                    Gradient(colors: [acc.opacity(currentState == .listening ? 0.30 : 0.16), .clear]),
                    center: CGPoint(x: cx, y: cy + 1.5 * u),
                    startRadius: 2 * u,
                    endRadius: haloR
                )
            )

            // 2. Sculptural pearl-slate rounded-"M" body.
            gc.fill(
                headPath,
                with: .linearGradient(
                    Gradient(colors: colors),
                    startPoint: CGPoint(x: cx, y: cy - 10 * u),
                    endPoint: CGPoint(x: cx, y: cy + 10 * u)
                )
            )

            // Crisp premium border (white top specular -> subtle brand accent bottom).
            gc.stroke(
                headPath,
                with: .linearGradient(
                    Gradient(colors: [.white.opacity(0.95), acc.opacity(0.55)]),
                    startPoint: CGPoint(x: cx, y: cy - 10 * u),
                    endPoint: CGPoint(x: cx, y: cy + 10 * u)
                ),
                lineWidth: max(0.85, 1.25 * u)
            )

            // Soft specular gloss inside the left & right "M" peaks.
            for side in [-1.0, 1.0] {
                let gx = cx + CGFloat(side) * 5.2 * u
                let gy = cy - 5.4 * u - archLift * 0.5
                gc.fill(
                    Path(ellipseIn: CGRect(x: gx - 3.0 * u, y: gy - 1.3 * u, width: 6.0 * u, height: 2.6 * u)),
                    with: .linearGradient(
                        Gradient(colors: [.white.opacity(0.75), .white.opacity(0.0)]),
                        startPoint: CGPoint(x: gx, y: gy - 1.3 * u),
                        endPoint: CGPoint(x: gx, y: gy + 1.3 * u)
                    )
                )
            }

            // 3. Subtle floating accent dot right in the "M" valley when thinking/listening.
            if currentState == .thinking || currentState == .listening || currentState == .done {
                let dx: CGFloat = currentState == .thinking ? CGFloat(sin(t * 3.0)) * 3.2 * u : 0
                let dy: CGFloat = currentState == .listening ? -CGFloat(abs(sin(t * 5.5))) * 1.4 * u : 0
                let dr: CGFloat = 1.65 * u
                let dotCenter = CGPoint(x: cx + dx, y: cy - 8.9 * u - archLift * 0.4 + dy)
                gc.fill(
                    Path(ellipseIn: CGRect(x: dotCenter.x - dr, y: dotCenter.y - dr, width: dr * 2, height: dr * 2)),
                    with: .color(acc)
                )
            }

            let g = gaze(t, u: u)
            let ink = Color(red: 0.11, green: 0.14, blue: 0.22)
            let eyeSpacing = 4.4 * u
            let eyeY = cy + 0.5 * u + g.y
            let blink = blinkFactor(t)

            // 4. Clean, iconic, friendly unisex eyes!
            for (idx, side) in [-1.0, 1.0].enumerated() {
                let isLeft = idx == 0
                let isWinking = isWink && !isLeft
                let ex = cx + CGFloat(side) * eyeSpacing + g.x

                if currentState == .done || isWinking {
                    var arc = Path()
                    let aw = 2.4 * u, ah = 1.7 * u
                    arc.move(to: CGPoint(x: ex - aw, y: eyeY + ah * 0.4))
                    arc.addQuadCurve(to: CGPoint(x: ex + aw, y: eyeY + ah * 0.4),
                                     control: CGPoint(x: ex, y: eyeY - ah * 1.25))
                    gc.stroke(arc, with: .color(ink),
                              style: StrokeStyle(lineWidth: max(1.15, 1.85 * u), lineCap: .round))
                } else if currentState == .paused || currentState == .waiting {
                    let ew = 4.2 * u, eh = 1.75 * u
                    gc.fill(Path(roundedRect: CGRect(x: ex - ew / 2, y: eyeY - eh / 2, width: ew, height: eh), cornerRadius: eh / 2),
                            with: .color(ink.opacity(0.82)))
                } else if currentState == .error {
                    var eCtx = gc
                    eCtx.translateBy(x: ex, y: eyeY)
                    eCtx.rotate(by: .degrees(isLeft ? -18 : 18))
                    let ew = 4.0 * u, eh = 2.2 * u
                    eCtx.fill(Path(roundedRect: CGRect(x: -ew / 2, y: -eh / 2, width: ew, height: eh), cornerRadius: eh / 2),
                              with: .color(ink))
                } else {
                    let boost: CGFloat = currentState == .listening ? CGFloat(1.0 + min(0.20, currentMic * 0.30)) : 1.0
                    let hScale: CGFloat = currentState == .working ? 0.80 : (currentState == .thinking ? 0.90 : blink)
                    let ew = 3.7 * u * boost
                    let eh = max(1.25 * u, 4.9 * u * boost * hScale)
                    let er = CGRect(x: ex - ew / 2, y: eyeY - eh / 2, width: ew, height: eh)

                    gc.fill(Path(roundedRect: er, cornerRadius: min(ew, eh) / 2), with: .color(ink))
                    if hScale > 0.42 {
                        let cr = 0.78 * u * boost
                        gc.fill(Path(ellipseIn: CGRect(x: er.minX + 0.6 * u, y: er.minY + 0.7 * u, width: cr * 2, height: cr * 2)),
                                with: .color(.white.opacity(0.95)))
                    }
                }
            }

            // 5. Minimal friendly mouth.
            let mx = cx + g.x * 0.45
            let my = cy + 4.4 * u + g.y * 0.3
            switch currentState {
            case .listening:
                let mr = CGFloat(1.15 + min(0.85, currentMic * 1.3)) * u
                gc.fill(Path(ellipseIn: CGRect(x: mx - mr, y: my - mr * 0.8, width: mr * 2, height: mr * 1.6)),
                        with: .color(ink.opacity(0.85)))
            case .thinking:
                let mw = 2.9 * u, mh = 1.15 * u
                gc.fill(Path(roundedRect: CGRect(x: mx - mw / 2, y: my - mh / 2, width: mw, height: mh), cornerRadius: mh / 2),
                        with: .color(ink.opacity(0.68)))
            case .error:
                var frown = Path()
                frown.move(to: CGPoint(x: mx - 2.2 * u, y: my + 0.7 * u))
                frown.addQuadCurve(to: CGPoint(x: mx + 2.2 * u, y: my + 0.7 * u),
                                   control: CGPoint(x: mx, y: my - 1.4 * u))
                gc.stroke(frown, with: .color(ink.opacity(0.85)),
                          style: StrokeStyle(lineWidth: max(0.85, 1.25 * u), lineCap: .round))
            default:
                let sw = (currentState == .done ? 3.0 : 2.2) * u
                let sd = (currentState == .done ? 2.2 : 1.4) * u
                var smile = Path()
                smile.move(to: CGPoint(x: mx - sw, y: my - 0.25 * u))
                smile.addQuadCurve(to: CGPoint(x: mx + sw, y: my - 0.25 * u),
                                   control: CGPoint(x: mx, y: my + sd))
                gc.stroke(smile, with: .color(ink.opacity(currentState == .done ? 0.92 : 0.80)),
                          style: StrokeStyle(lineWidth: max(0.85, 1.25 * u), lineCap: .round))
            }
        }
        .frame(width: s, height: s)
        .drawingGroup()
    }
}

/// The companion body with its state effects. 28 x 28.
public struct BuddyView: View {
    public let state: BuddyState
    public var micLevel: Double = 0
    public var time: Double = 0
    public var breath: Double = 0
    public var burst: Double? = nil  // seconds since a done burst started

    public init(state: BuddyState, micLevel: Double = 0, time: Double = 0, breath: Double = 0, burst: Double? = nil) {
        self.state = state
        self.micLevel = micLevel
        self.time = time
        self.breath = breath
        self.burst = burst
    }

    public var body: some View {
        let reduce = Theme.Motion.reduce
        ZStack {
            if state == .listening {
                let lv = micLevel
                Circle().stroke(Color(red: 0.16, green: 0.68, blue: 1.0), lineWidth: 1.6)
                    .frame(width: 24, height: 24)
                    .scaleEffect(reduce ? 1.3 : 1 + lv * 0.9)
                    .opacity(reduce ? 0.2 + lv * 0.5 : 0.55)
                if !reduce {
                    Circle().stroke(Color(red: 0.16, green: 0.68, blue: 1.0), lineWidth: 1.2)
                        .frame(width: 24, height: 24)
                        .scaleEffect(1.3 + lv * 1.3)
                        .opacity(0.24)
                }
            }
            if let b = burst, b < 0.6 {
                Circle().stroke(Theme.Palette.landed, lineWidth: 2)
                    .frame(width: 24, height: 24)
                    .scaleEffect(0.6 + 1.6 * (b / 0.6))
                    .opacity(0.5 * (1 - b / 0.6))
            }
            MatryFaceView(state: state, size: 28, micLevel: micLevel, time: time)
        }
        .frame(width: 28, height: 28)
        .compositingGroup()
        .scaleEffect(1 + 0.04 * breath)
        .offset(y: -1.6 * breath)
        .animation(.easeInOut(duration: Theme.Duration.fast), value: state)
        .accessibilityHidden(true)
    }
}

extension BuddyState {
    var usesCanopy: Bool { !(self == .waiting || self == .paused || self == .error) }
}

/// A light band sweeping across at 115 degrees every 1.1 s.
struct ShimmerBand: View {
    let time: Double
    var body: some View {
        let phase: Double = time.truncatingRemainder(dividingBy: 1.1) / 1.1
        let colors: [Color] = [Color.clear, Color.white.opacity(0.8), Theme.Palette.sky.opacity(0.5), Color.clear]
        let x: CGFloat = -24 + 48 * CGFloat(phase)
        return LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
            .frame(width: 14, height: 48)
            .rotationEffect(.degrees(25))
            .offset(x: x)
            .frame(width: 28, height: 28)
    }
}

/// Capsule under the buddy: state dot, word, stop button.
public struct LabelPill: View {
    public let state: BuddyState
    public let text: String
    public var time: Double = 0
    public var onStop: () -> Void

    public init(state: BuddyState, text: String, time: Double = 0, onStop: @escaping () -> Void) {
        self.state = state
        self.text = text
        self.time = time
        self.onStop = onStop
    }

    public var body: some View {
        HStack(spacing: 7) {
            Circle().fill(state.dot).frame(width: 6, height: 6)
                .opacity(state == .listening ? 0.55 + 0.45 * cos(2 * .pi * time / 1.2) : 1)
            labelText
            Button(action: onStop) {
                ZStack {
                    Circle().fill(Theme.Palette.ink.opacity(0.10))
                    RoundedRectangle(cornerRadius: 1.5).fill(Theme.Palette.ink).frame(width: 7, height: 7)
                }
                .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop task")
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: 26)
        .floatingSurface(Capsule(), material: .ultraThinMaterial)
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Matry, \(text)")
    }

    @ViewBuilder var labelText: some View {
        let t = Text(text).font(Theme.Typography.label).foregroundStyle(Theme.Palette.ink)
        if state == .thinking && !Theme.Motion.reduce {
            let phase = time.truncatingRemainder(dividingBy: 1.1) / 1.1
            t.overlay(
                LinearGradient(stops: [.init(color: .clear, location: max(0, phase - 0.25)),
                                       .init(color: Theme.Palette.sky, location: phase),
                                       .init(color: .clear, location: min(1, phase + 0.25))],
                               startPoint: .leading, endPoint: .trailing)
                    .mask(t)
            )
        } else {
            t.contentTransition(.interpolate)
        }
    }
}

/// Countdown ring + summary + Cancel / Now. Replaces the label pill.
public struct ConfirmPill: View {
    public let summary: String
    public let remaining: Double
    public let total: Double
    public var hovering = false
    public var onApprove: (BuddyModel.ConfirmSource) -> Void
    public var onCancel: () -> Void

    public init(summary: String, remaining: Double, total: Double, hovering: Bool = false,
                onApprove: @escaping (BuddyModel.ConfirmSource) -> Void, onCancel: @escaping () -> Void)
    {
        self.summary = summary
        self.remaining = remaining
        self.total = total
        self.hovering = hovering
        self.onApprove = onApprove
        self.onCancel = onCancel
    }

    public var body: some View {
        let secs = Int(remaining.rounded(.up))
        HStack(spacing: 8) {
            ZStack {
                Circle().stroke(hovering ? Theme.Palette.hold.opacity(0.2) : Theme.Palette.ink.opacity(0.12), lineWidth: 2.2)
                Circle().trim(from: 0, to: total > 0 ? remaining / total : 0)
                    .stroke(Theme.Palette.hold, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(secs)").font(Theme.Typography.monoStrong).foregroundStyle(Theme.Palette.ink)
            }
            .frame(width: 22, height: 22)
            Text(summary).font(Theme.Typography.label).foregroundStyle(Theme.Palette.ink).lineLimit(1)
            Text("in \(secs) s").font(Theme.Typography.callout.monospacedDigit()).foregroundStyle(Theme.Palette.ink2)
            Rectangle().fill(Theme.Palette.hairlineStrong).frame(width: 0.5, height: 18)
            Button("Cancel", action: onCancel)
                .buttonStyle(PillTextButton(color: Theme.Palette.ink, filled: true))
                .keyboardShortcut(.cancelAction)
            // No Return shortcut: a Return still on its way from the agent's
            // own typed line must never approve. Esc still cancels.
            Button("Now") { onApprove(Self.buttonSource()) }
                .buttonStyle(PillTextButton(color: Theme.Palette.canopy, filled: false))
        }
        .padding(.leading, 6)
        .padding(.trailing, 6)
        .frame(height: 34)
        .floatingSurface(Capsule(), material: .ultraThinMaterial)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Matry wants to \(summary.lowercased()) in \(secs) seconds")
        .accessibilityAction(named: "Cancel", onCancel)
        .accessibilityAction(named: "Do it now") { onApprove(.accessibility) }
    }

    /// A click, or a key on the focused button (full keyboard access).
    static func buttonSource() -> BuddyModel.ConfirmSource {
        switch (NSApp as NSApplication?)?.currentEvent?.type {
        case .keyDown?, .keyUp?: return .key
        default: return .click
        }
    }
}

struct PillTextButton: ButtonStyle {
    let color: Color
    let filled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Typography.label)
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(Capsule().fill(filled ? Theme.Palette.ink.opacity(configuration.isPressed ? 0.14 : 0.07) : .clear))
            .contentShape(Capsule())
    }
}

/// Rounded bubble with a tail toward the buddy.
public struct BubbleShape: Shape {
    public var tailOnLeft: Bool
    public func path(in r: CGRect) -> Path {
        let tail: CGFloat = 8
        let rect = CGRect(x: tailOnLeft ? r.minX + tail : r.minX, y: r.minY, width: r.width - tail, height: r.height)
        var p = Path(roundedRect: rect, cornerRadius: min(Theme.Radius.bubble, rect.height / 2), style: .continuous)
        let cy = r.midY
        if tailOnLeft {
            p.move(to: CGPoint(x: rect.minX + 1, y: cy - 5))
            p.addQuadCurve(to: CGPoint(x: r.minX, y: cy), control: CGPoint(x: rect.minX - 2, y: cy - 1))
            p.addQuadCurve(to: CGPoint(x: rect.minX + 1, y: cy + 5), control: CGPoint(x: rect.minX - 2, y: cy + 1))
        } else {
            p.move(to: CGPoint(x: rect.maxX - 1, y: cy - 5))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: cy), control: CGPoint(x: rect.maxX + 2, y: cy - 1))
            p.addQuadCurve(to: CGPoint(x: rect.maxX - 1, y: cy + 5), control: CGPoint(x: rect.maxX + 2, y: cy + 1))
        }
        return p
    }
}

public struct SpeechBubble: View {
    public let bubble: BuddyModel.Bubble
    public let time: Double
    public let tailOnLeft: Bool

    public var body: some View {
        let shown = String(bubble.text.prefix(bubble.visible(at: time)))
        HStack(spacing: 1) {
            Text(shown)
                .font(Theme.Typography.bubble)
                .foregroundStyle(bubble.style == .transcript ? Theme.Palette.ink2 : Theme.Palette.ink)
            if bubble.style == .transcript {
                Rectangle().fill(Theme.Palette.canopy).frame(width: 1.5, height: 15)
                    .opacity(time.truncatingRemainder(dividingBy: 1) < 0.5 ? 1 : 0)
            }
        }
        .lineLimit(4)
        .frame(maxWidth: 240 - 24, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 9)
        .padding(.leading, 12 + (tailOnLeft ? 8 : 0))
        .padding(.trailing, 12 + (tailOnLeft ? 0 : 8))
        .floatingSurface(BubbleShape(tailOnLeft: tailOnLeft), material: .regularMaterial)
        .opacity(bubble.opacity(at: time))
        .offset(y: -4 * (1 - bubble.opacity(at: time)))
        .accessibilityHidden(true)
    }
}
