import AppKit
import SwiftUI

/// Freefall design tokens. Every colour, font,
/// radius, spring and timing used by the overlay and the app comes from here.
public enum Theme {
    /// Light/dark colour from two hex values (alpha optional).
    static func dynamic(_ light: UInt32, _ dark: UInt32, la: CGFloat = 1, da: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { app in
            let isDark = app.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil
            return isDark ? NSColor(hex: dark, alpha: da) : NSColor(hex: light, alpha: la)
        })
    }

    public enum Palette {
        // macOS 27 Liquid Glass palette: native system blue accent, true semantic inks,
        // and translucent frosted surfaces with crisp specular hairlines.
        public static let canopy = dynamic(0x007AFF, 0x0A84FF)
        public static let canopyHi = dynamic(0x409CFF, 0x4DA3FF)
        public static let canopyDeep = dynamic(0x0062CC, 0x0071E3)
        public static let canopySoft = dynamic(0x007AFF, 0x0A84FF, la: 0.13, da: 0.20)
        public static let sky = dynamic(0x32ADE6, 0x64D2FF)
        public static let hold = dynamic(0xFF9500, 0xFF9F0A)
        public static let holdDeep = dynamic(0xC93400, 0xFFD426)
        public static let cutaway = dynamic(0xFF3B30, 0xFF453A)
        public static let landed = dynamic(0x28CD41, 0x30D158)
        public static let ink = Color(nsColor: .labelColor)
        public static let ink2 = Color(nsColor: .secondaryLabelColor)
        public static let ink3 = Color(nsColor: .tertiaryLabelColor)
        public static let hairline = dynamic(0x000000, 0xFFFFFF, la: 0.08, da: 0.12)
        public static let hairlineStrong = dynamic(0x000000, 0xFFFFFF, la: 0.14, da: 0.20)
        public static let specularTop = dynamic(0xFFFFFF, 0xFFFFFF, la: 0.65, da: 0.24)
        public static let specularBottom = dynamic(0xFFFFFF, 0xFFFFFF, la: 0.12, da: 0.05)
        public static let surface = dynamic(0xFFFFFF, 0x1E1E22, la: 0.94, da: 0.92)
        public static let surfaceSunken = dynamic(0x000000, 0xFFFFFF, la: 0.045, da: 0.065)
        public static let materialTint = dynamic(0xFFFFFF, 0x1C1C20, la: 0.42, da: 0.46)
        public static let stratos = Color(nsColor: NSColor(hex: 0x0B1020))
    }

    public enum Gradient {
        public static func colors(for s: BuddyState) -> [Color] {
            switch s {
            case .waiting, .paused: return [Palette.hold.opacity(0.85), Palette.hold, Palette.holdDeep]
            case .error: return [Palette.cutaway.opacity(0.85), Palette.cutaway, Palette.cutaway]
            default: return [Palette.canopyHi, Palette.canopy, Palette.canopyDeep]
            }
        }
        public static func body(for s: BuddyState) -> LinearGradient {
            LinearGradient(colors: colors(for: s), startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        /// Altitude: high (cool) to horizon (warm), for onboarding art.
        public static let altitude = LinearGradient(
            colors: [Color(nsColor: NSColor(hex: 0x8DB3EC)), Color(nsColor: NSColor(hex: 0xC9D3EA)), Color(nsColor: NSColor(hex: 0xF6C9A8)), Color(nsColor: NSColor(hex: 0xF4A27C))],
            startPoint: .top, endPoint: .bottom)
    }

    public enum Typography {
        // Native macOS SF Pro semantic text styles (exact match for macOS 27 UI).
        public static let display = Font.system(.largeTitle, weight: .semibold)
        public static let title = Font.system(.title3, weight: .semibold)
        public static let headline = Font.system(.headline, weight: .semibold)
        public static let body = Font.system(.body)
        public static let bubble = Font.system(.body, weight: .medium)
        public static let label = Font.system(.subheadline, weight: .semibold)
        public static let callout = Font.system(.callout)
        public static let caption = Font.system(.caption, weight: .medium)
        public static let mono = Font.system(.caption).monospacedDigit()
        public static let monoStrong = Font.system(.caption, weight: .semibold).monospacedDigit()
    }

    public enum Radius {
        public static let bubble: CGFloat = 18, popover: CGFloat = 22, window: CGFloat = 20, card: CGFloat = 14
        public static let field: CGFloat = 16, button: CGFloat = 14, segment: CGFloat = 12, keycap: CGFloat = 6
    }

    public enum Space {
        public static let s4: CGFloat = 4, s6: CGFloat = 6, s8: CGFloat = 8, s12: CGFloat = 12
        public static let s16: CGFloat = 16, s20: CGFloat = 20, s24: CGFloat = 24, s32: CGFloat = 32
        public static let popoverPadding: CGFloat = 14
    }

    public enum Motion {
        public static var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        static func spring(_ r: Double, _ d: Double) -> Animation {
            reduce ? .easeOut(duration: 0.2) : .spring(response: r, dampingFraction: d)
        }
        public static var snappy: Animation { spring(0.28, 0.82) }
        public static var buddy: Animation { spring(0.42, 0.72) }
        public static var soft: Animation { spring(0.55, 0.90) }
        public static var pop: Animation { spring(0.32, 0.60) }
    }

    public enum Duration {
        public static let micro = 0.12, fast = 0.18, base = 0.24, slow = 0.40
    }

    public enum Buddy {
        public static let size: CGFloat = 28
        public static let tip = CGPoint(x: 3, y: 3)
        public static let tipToCenter = CGSize(width: 13, height: 13)
        public static let restOffset = CGSize(width: 24, height: 20)
        public static let breathPeriod: Double = 3.6
        public static func flightDuration(_ d: CGFloat) -> Double { min(max(Double(d) / 900, 0.55), 1.2) / speed.factor }

        /// How fast the companion glides to a target (Settings > Drawings).
        public enum Speed: String, CaseIterable, Sendable {
            case slow, normal, fast
            public var factor: Double { self == .slow ? 0.65 : self == .fast ? 1.6 : 1 }
        }
        nonisolated(unsafe) public static var speed: Speed = .normal
        public static func arcLift(_ d: CGFloat) -> CGFloat { min(d * 0.22, 110) }
        public static let trailSamples = 12
        public static let trailStep: Double = 0.022
        public static let maxTilt: Double = 40
        public static let pillGap: CGFloat = 22
    }

    public enum Accessibility {
        public static var increaseContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
        public static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    }
}

/// What the Drop shows. One mapping from protocol labels, in one place.
public enum BuddyState: String, CaseIterable, Sendable {
    case idle, listening, thinking, working, waiting, paused, error, done

    public init(label: String) {
        switch label {
        case "Listening": self = .listening
        case "Thinking": self = .thinking
        case "Working": self = .working
        case "Paused": self = .paused
        case "Waiting for you": self = .waiting
        default: self = .idle
        }
    }

    public var word: String {
        switch self {
        case .idle: return ""
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .working: return "Working"
        case .waiting: return "Waiting for you"
        case .paused: return "Paused"
        case .error: return "Error"
        case .done: return "Done"
        }
    }

    public var dot: Color {
        switch self {
        case .waiting, .paused: return Theme.Palette.hold
        case .error: return Theme.Palette.cutaway
        case .done: return Theme.Palette.landed
        default: return Theme.Palette.canopy
        }
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// Real macOS 26/27 Liquid Glass surface (`.glassEffect`) with an AppKit
/// `NSVisualEffectView` fallback for macOS 14–15, honouring Reduce Transparency
/// and Increase Contrast.
public struct FloatingSurface<S: Shape>: ViewModifier {
    let shape: S
    let material: Material
    public func body(content: Content) -> some View {
        let solid = Theme.Accessibility.reduceTransparency || Theme.Accessibility.increaseContrast
            || ProcessInfo.processInfo.environment["FREEFALL_SOLID"] == "1"
        if solid {
            content
                .background(shape.fill(Theme.Palette.surface))
                .overlay(
                    shape.stroke(
                        Theme.Accessibility.increaseContrast ? Theme.Palette.ink.opacity(0.45) : Theme.Palette.hairlineStrong,
                        lineWidth: Theme.Accessibility.increaseContrast ? 1 : 0.5
                    )
                )
                .shadow(color: .black.opacity(0.18), radius: 22, y: 12)
        } else if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular, in: shape)
                .shadow(color: .black.opacity(0.22), radius: 24, y: 12)
                .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
        } else {
            content
                .background(
                    VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow)
                        .clipShape(shape)
                )
                .overlay(
                    shape.stroke(
                        LinearGradient(
                            colors: [Theme.Palette.specularTop, Theme.Palette.specularBottom, Theme.Palette.hairline],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                )
                .shadow(color: .black.opacity(0.18), radius: 22, y: 12)
        }
    }
}

/// Real behind-window blur for AppKit windows and pre-macOS 26 fallback.
public struct VisualEffectBackground: NSViewRepresentable {
    public var material: NSVisualEffectView.Material = .hudWindow
    public var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    public var state: NSVisualEffectView.State = .active

    public init(material: NSVisualEffectView.Material = .hudWindow,
                blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
                state: NSVisualEffectView.State = .active) {
        self.material = material
        self.blendingMode = blendingMode
        self.state = state
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blendingMode
        v.state = state
        return v
    }

    public func updateNSView(_ v: NSVisualEffectView, context: Context) {
        v.material = material
        v.blendingMode = blendingMode
        v.state = state
    }
}

extension View {
    public func floatingSurface<S: Shape>(_ shape: S, material: Material = .ultraThinMaterial) -> some View {
        modifier(FloatingSurface(shape: shape, material: material))
    }

    @ViewBuilder
    public func nativeGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        if Theme.Accessibility.reduceTransparency || Theme.Accessibility.increaseContrast
            || ProcessInfo.processInfo.environment["FREEFALL_SOLID"] == "1" {
            self.background(shape.fill(Theme.Palette.surfaceSunken))
                .overlay(shape.stroke(Theme.Palette.hairlineStrong, lineWidth: 0.5))
        } else if #available(macOS 26.0, *) {
            if interactive {
                self.glassEffect(.regular.interactive(), in: shape)
            } else {
                self.glassEffect(.regular, in: shape)
            }
        } else {
            self.background(shape.fill(Theme.Palette.surfaceSunken))
                .overlay(shape.stroke(Theme.Palette.hairline, lineWidth: 0.5))
        }
    }

    /// Ultra-clean Safari-style clear glass pill for search/address inputs.
    @ViewBuilder
    public func safariSearchGlass<S: Shape>(in shape: S, focused: Bool) -> some View {
        if Theme.Accessibility.reduceTransparency || Theme.Accessibility.increaseContrast
            || ProcessInfo.processInfo.environment["FREEFALL_SOLID"] == "1" {
            self.background(shape.fill(Theme.Palette.surfaceSunken))
                .overlay(shape.stroke(focused ? Theme.Palette.canopy : Theme.Palette.hairlineStrong, lineWidth: focused ? 1.5 : 0.75))
        } else if #available(macOS 26.0, *) {
            self.background(shape.fill(Color.primary.opacity(focused ? 0.045 : 0.03)))
                .glassEffect(.clear.interactive(), in: shape)
                .overlay(
                    shape.stroke(
                        LinearGradient(
                            colors: focused
                                ? [Theme.Palette.canopy.opacity(0.65), Theme.Palette.canopy.opacity(0.35)]
                                : [Color.white.opacity(0.45), Color.primary.opacity(0.10)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: focused ? 1.25 : 0.6
                    )
                )
                .shadow(color: focused ? Theme.Palette.canopy.opacity(0.20) : .black.opacity(0.06), radius: focused ? 8 : 3, y: 1)
        } else {
            self.background(shape.fill(Color.primary.opacity(0.05)))
                .overlay(shape.stroke(focused ? Theme.Palette.canopy.opacity(0.6) : Theme.Palette.hairline, lineWidth: focused ? 1.25 : 0.6))
        }
    }
}
