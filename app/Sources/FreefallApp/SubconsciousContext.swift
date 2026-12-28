import Foundation
import FreefallCore

/// Gives Matry a "subconscious" awareness of real-time context (current clock,
/// day, date, part of day) plus 0 ms instant local answers so simple questions
/// feel genuinely instantaneous instead of waiting on a remote LLM.
enum SubconsciousContext {
    enum PartOfDay: String {
        case earlyMorning // 5-8
        case morning      // 9-11
        case afternoon    // 12-16
        case evening      // 17-20
        case night        // 21-23
        case lateNight    // 0-4
    }

    static func partOfDay(at date: Date = Date()) -> PartOfDay {
        let hour = Calendar.current.component(.hour, from: date)
        switch hour {
        case 5...8: return .earlyMorning
        case 9...11: return .morning
        case 12...16: return .afternoon
        case 17...20: return .evening
        case 21...23: return .night
        default: return .lateNight
        }
    }

    /// Natural time-aware greeting using the user's preferred name when known.
    static func greeting(for profile: MemoryStore.Profile, at date: Date = Date()) -> String {
        let addr = profile.preferredAddress
        let namePart = addr.isEmpty ? "" : ", \(addr)"
        switch partOfDay(at: date) {
        case .earlyMorning:
            return "Good morning\(namePart). Early start today—I'm listening."
        case .morning:
            return "Good morning\(namePart). Ready whenever you are."
        case .afternoon:
            return "Good afternoon\(namePart). How's the day going?"
        case .evening:
            return "Good evening\(namePart). What are we working on?"
        case .night:
            return addr.isEmpty
                ? "Hey, winding down or still getting things done?"
                : "Hey \(addr), winding down or still getting things done?"
        case .lateNight:
            return addr.isEmpty
                ? "Hey, you're up late. Take it easy—what do you need?"
                : "Hey \(addr), you're up late. Take it easy—what do you need?"
        }
    }

    /// Short live context string fed into Q&A, Live Call, and planning prompts.
    static func promptLine(at date: Date = Date()) -> String {
        let df = DateFormatter()
        df.dateFormat = "EEEE, MMMM d, yyyy 'at' h:mm a"
        let part = partOfDay(at: date)
        let label: String
        switch part {
        case .earlyMorning: label = "early morning"
        case .morning: label = "morning"
        case .afternoon: label = "afternoon"
        case .evening: label = "evening"
        case .night: label = "night"
        case .lateNight: label = "late night"
        }
        return "Current local time: \(df.string(from: date)) (\(label))."
    }

    /// Answers common real-time questions locally in **0 ms** (no LLM round-trip).
    static func instantAnswer(for raw: String, profile: MemoryStore.Profile, at date: Date = Date()) -> String? {
        let lower = raw.lowercased()
            .replacingOccurrences(of: "?", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Current time
        if matchesAny(lower, ["what time is it", "what's the time", "whats the time", "current time", "tell me the time", "time right now", "time now"]) {
            let tf = DateFormatter()
            tf.dateFormat = "h:mm a"
            return "It's \(tf.string(from: date))."
        }

        // 2. Today's date / day of week
        if matchesAny(lower, ["what's today's date", "whats today's date", "today's date", "todays date", "what is the date", "what date is it", "current date"]) {
            let df = DateFormatter()
            df.dateFormat = "EEEE, MMMM d, yyyy"
            return "Today is \(df.string(from: date))."
        }
        if matchesAny(lower, ["what day is it", "what day is today", "which day is today"]) {
            let df = DateFormatter()
            df.dateFormat = "EEEE"
            return "It's \(df.string(from: date))."
        }

        // 3. Time-of-day greetings
        if lower.split(separator: " ").count <= 5 {
            if matchesAny(lower, ["good morning", "good afternoon", "good evening", "good night"]) {
                if lower.contains("good night") {
                    let addr = profile.preferredAddress
                    return addr.isEmpty ? "Good night. Sleep well." : "Good night, \(addr). Sleep well."
                }
                return greeting(for: profile, at: date)
            }
            if matchesAny(lower, ["how are you", "how's it going", "hows it going", "what's up", "whats up"]) {
                let addr = profile.preferredAddress
                let p = partOfDay(at: date)
                if p == .lateNight {
                    return addr.isEmpty ? "Doing good—though it's pretty late. What's on your mind?" : "Doing good, \(addr)—though it's pretty late. What's on your mind?"
                }
                return addr.isEmpty ? "Doing great, thanks for asking. What can I help with?" : "Doing great, \(addr). What can I help with?"
            }
        }

        // 4. Instant percentage math: "18% of 2400" / "18 percent of 2400"
        if let pct = evalPercent(lower) {
            return pct
        }

        // 5. Instant arithmetic: "45 * 12", "120 + 85", "500 divided by 4"
        if let math = evalSimpleArithmetic(lower) {
            return math
        }

        return nil
    }

    private static func evalPercent(_ lower: String) -> String? {
        let pattern = #"(\d+(?:\.\d+)?)\s*(?:%|percent)\s+of\s+(\d+(?:\.\d+)?)"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
              let r1 = Range(m.range(at: 1), in: lower),
              let r2 = Range(m.range(at: 2), in: lower),
              let pct = Double(lower[r1]),
              let base = Double(lower[r2]) else { return nil }
        let val = (pct / 100.0) * base
        return "That's \(formatNumber(val))."
    }

    private static func evalSimpleArithmetic(_ lower: String) -> String? {
        let normalized = lower
            .replacingOccurrences(of: "multiplied by", with: "*")
            .replacingOccurrences(of: "times", with: "*")
            .replacingOccurrences(of: " x ", with: " * ")
            .replacingOccurrences(of: "divided by", with: "/")
            .replacingOccurrences(of: "plus", with: "+")
            .replacingOccurrences(of: "minus", with: "-")
        let pattern = #"(\d+(?:\.\d+)?)\s*([+\-*/])\s*(\d+(?:\.\d+)?)"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: normalized, range: NSRange(normalized.startIndex..., in: normalized)),
              let r1 = Range(m.range(at: 1), in: normalized),
              let ro = Range(m.range(at: 2), in: normalized),
              let r2 = Range(m.range(at: 3), in: normalized),
              let a = Double(normalized[r1]),
              let b = Double(normalized[r2]) else { return nil }
        let op = normalized[ro]
        let res: Double
        switch op {
        case "+": res = a + b
        case "-": res = a - b
        case "*": res = a * b
        case "/":
            guard b != 0 else { return "You can't divide by zero." }
            res = a / b
        default: return nil
        }
        return "That's \(formatNumber(res))."
    }

    private static func formatNumber(_ v: Double) -> String {
        if v.rounded() == v { return String(Int(v)) }
        return String(format: "%.2f", v)
    }

    private static func matchesAny(_ lower: String, _ phrases: [String]) -> Bool {
        phrases.contains { lower.contains($0) }
    }
}
