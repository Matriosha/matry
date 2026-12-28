import Foundation
import FreefallCore

/// Lightweight on-device mood & empathy helper for Matry Live Call.
///
/// Detects emotional cues from spoken words so Matry responds like a caring,
/// attentive companion rather than giving flat robotic acknowledgments.
enum UserMood: String, Equatable, Sendable {
    case neutral
    case happy
    case sad
    case frustrated
    case stressed
    case tired
}

enum MoodEngine {
    static func detect(in text: String) -> UserMood {
        let lower = text.lowercased()

        let sadCues = [
            "feeling sad", "i am sad", "i'm sad", "so sad", "feeling low", "feeling down",
            "bad day", "rough day", "terrible day", "heartbroken", "lonely", "miss her", "miss him",
            "depressed", "crying", "upset", "hurt", "disappointed in myself", "not feeling good",
            "no mood", "nothing feels good",
        ]
        if sadCues.contains(where: { lower.contains($0) }) { return .sad }

        let frustratedCues = [
            "frustrated", "annoyed", "so annoying", "not working", "keeps failing", "why is it failing",
            "this sucks", "hate this", "stupid", "damn", "ugh", "arrgh", "fed up", "angry",
            "disappointed", "irritating", "buggy", "broken again",
        ]
        if frustratedCues.contains(where: { lower.contains($0) }) { return .frustrated }

        let stressedCues = [
            "stressed", "overwhelmed", "anxious", "panic", "too much work", "deadline",
            "worried", "nervous", "pressure", "scared",
        ]
        if stressedCues.contains(where: { lower.contains($0) }) { return .stressed }

        let tiredCues = [
            "so tired", "i'm tired", "exhausted", "sleepy", "drained", "burned out", "burnout",
            "need a break", "long day", "low energy", "headache",
        ]
        if tiredCues.contains(where: { lower.contains($0) }) { return .tired }

        let happyCues = [
            "i'm happy", "so happy", "awesome", "amazing", "yay", "finally worked", "we did it",
            "great news", "love this", "feeling great", "best day", "proud", "excited",
        ]
        if happyCues.contains(where: { lower.contains($0) }) { return .happy }

        return .neutral
    }

    /// Returns a warm, direct empathetic reply for purely emotional check-ins (no task attached),
    /// or `nil` when the message also contains an actionable request.
    static func empatheticCheckInReply(
        mood: UserMood,
        text: String,
        profile: MemoryStore.Profile
    ) -> String? {
        guard profile.empathyEnabled, mood != .neutral else { return nil }
        let lower = text.lowercased()
        // If user also gave a concrete computer command, let the action run with a softer ack instead.
        let actionHints = ["open ", "play ", "search ", "send ", "write ", "scroll ", "click ", "close "]
        if actionHints.contains(where: { lower.contains($0) }) { return nil }
        // Don't hijack explicit factual questions unless clearly emotional.
        if text.split(separator: " ").count > 18 { return nil }

        let addr = profile.preferredAddress
        let prefix = addr.isEmpty ? "" : "\(addr), "
        let wantsJoke = lower.contains("joke") || lower.contains("cheer me up") || lower.contains("make me laugh")

        if wantsJoke || (mood == .sad && profile.tone == .playful) {
            let jokes = [
                "Why do programmers prefer dark mode? Because light attracts bugs. Hope that cracked even a tiny smile.",
                "Why did the computer catch a cold? Because it left too many windows open.",
                "I tried to tell a joke about Wi-Fi, but I'm not sure if you got the connection.",
            ]
            return jokes[Int.random(in: 0..<jokes.count)]
        }

        switch mood {
        case .sad:
            return "\(prefix)I'm really sorry it's been a rough day. Take a breath—I'm right here with you. Want to talk about it, hear a quick joke, or should I put on some calming music?"
        case .frustrated:
            return "\(prefix)I hear you, that sounds really frustrating. Take a second—tell me what you want to fix and we'll take it one simple step at a time."
        case .stressed:
            return "\(prefix)Take a slow breath—you don't have to carry everything at once. Tell me the one thing that matters most right now and I'll help clear it off your plate."
        case .tired:
            return "\(prefix)Sounds like you've pushed hard today. Lean back for a minute—I can handle the clicking quietly while you rest."
        case .happy:
            return addr.isEmpty
                ? "Love hearing that! That sounds awesome—what's next?"
                : "Love hearing that, \(addr)! You deserve it—what are we doing next?"
        case .neutral:
            return nil
        }
    }

    /// Short 1-line tone instruction attached to `voice.ask` so answers match the user's mood & profile.
    static func promptHint(mood: UserMood, profile: MemoryStore.Profile) -> String {
        guard profile.empathyEnabled else { return "" }
        let addr = profile.preferredAddress
        let who = addr.isEmpty ? "the user" : addr
        switch mood {
        case .sad:
            return "The user (\(who)) sounds sad or low right now. Be extra warm, gentle, caring, and reassuring."
        case .frustrated:
            return "The user (\(who)) sounds frustrated. Stay calm, validating, patient, and concise."
        case .stressed:
            return "The user (\(who)) sounds stressed or overwhelmed. Be soothing, grounding, and reassuring."
        case .tired:
            return "The user (\(who)) sounds tired. Keep your answer brief, gentle, and easy to follow."
        case .happy:
            return "The user (\(who)) sounds upbeat and happy. Match their warmth naturally."
        case .neutral:
            switch profile.tone {
            case .playful:
                return "Keep a light, friendly, slightly witty tone when speaking with \(who)."
            case .calm:
                return "Keep a calm, clear, concise tone when speaking with \(who)."
            case .warm:
                return "Keep a warm, natural, supportive tone when speaking with \(who)."
            }
        }
    }
}
