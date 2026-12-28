import Foundation
import FreefallCore

/// Extracts personal facts, profile fields, and friends/aliases from natural
/// spoken or typed turns. Never stores passwords, OTPs, API keys, or card data.
enum MemoryLearner {
    /// Returns a brief human summary (e.g. `"Remembered: Jamie (Friend)"`) if something new was learned.
    @discardableResult
    static func learn(from raw: String, into store: MemoryStore) -> String? {
        guard store.contents.profile.autoLearnEnabled else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 5 else { return nil }
        guard MemoryStore.clean(trimmed) != nil else { return nil } // drops secrets

        let lower = trimmed.lowercased()

        // 1. Name ("my name is Alex", "I am Alex")
        if let name = capture(in: trimmed, patterns: [
            #"(?:^|\b)my name is\s+([A-Z][a-z]+(?:\s+[A-Z][a-z]+)?)"#,
            #"(?:^|\b)my name is\s+([a-z]{2,20})"#,
        ]) {
            var p = store.contents.profile
            let cleanName = capitalized(name)
            if p.name.caseInsensitiveCompare(cleanName) != .orderedSame {
                p.name = cleanName
                store.updateProfile(p)
                return "Remembered: Your name is \(cleanName)"
            }
        }

        // 2. Call me ("call me Admin", "you can call me Boss")
        if let nickname = capture(in: trimmed, patterns: [
            #"(?:^|\b)(?:you can )?call me\s+([A-Za-z][A-Za-z0-9 ]{1,20}?)(?:[.!,]|$)"#,
        ]) {
            var p = store.contents.profile
            let cleanNick = capitalized(nickname.trimmingCharacters(in: .whitespaces))
            if !cleanNick.isEmpty && p.callMe.caseInsensitiveCompare(cleanNick) != .orderedSame {
                p.callMe = cleanNick
                store.updateProfile(p)
                return "Remembered: I'll call you \(cleanNick)"
            }
        }

        // 3. Profession ("I work as a developer", "I'm a designer")
        if let role = capture(in: trimmed, patterns: [
            #"(?:^|\b)(?:i work as|i am|i'm)\s+(?:an?|the)\s+([a-z][a-z ]{2,35}?)(?:\s+and\b|\s+in\b|[.!,]|$)"#,
        ]) {
            let cleanRole = role.trimmingCharacters(in: .whitespaces)
            let ignore = ["feeling", "sad", "happy", "tired", "frustrated", "bit", "little", "new", "good", "fan", "person", "friend", "human", "ready", "busy", "free", "back", "here"]
            if !ignore.contains(where: { cleanRole.lowercased().hasPrefix($0) }) {
                var p = store.contents.profile
                if p.profession.caseInsensitiveCompare(cleanRole) != .orderedSame {
                    p.profession = cleanRole
                    store.updateProfile(p)
                    return "Remembered: \(cleanRole)"
                }
            }
        }

        // 4. Currently working on ("I'm building ...", "I am working on ...")
        if let project = capture(in: trimmed, patterns: [
            #"(?:^|\b)(?:i am|i'm)\s+(?:currently\s+)?(?:working on|building)\s+(.{3,60}?)(?:[.!]|$)"#,
        ]) {
            let cleanProject = project.trimmingCharacters(in: .whitespaces)
            var p = store.contents.profile
            if p.doingNow.caseInsensitiveCompare(cleanProject) != .orderedSame {
                p.doingNow = cleanProject
                store.updateProfile(p)
                return "Remembered: Working on \(cleanProject)"
            }
        }

        // 5. Friend / family / contact ("my best friend is Jamie", "my brother Rahul uses WhatsApp")
        if let relMatch = capturePair(in: trimmed, pattern: #"(?:^|\b)my\s+(best friend|friend|brother|sister|mom|mother|dad|father|wife|husband|girlfriend|boyfriend|partner|boss|manager|colleague|client)\s+(?:is\s+|named\s+)?([A-Za-z]{2,24})"#) {
            let rel = capitalized(relMatch.0)
            let personName = capitalized(relMatch.1)
            if !["is", "and", "the", "a", "my", "on", "in"].contains(personName.lowercased()) {
                let app = lower.contains("messages") || lower.contains("imessage") ? "Messages"
                    : lower.contains("mail") || lower.contains("email") ? "Mail"
                    : "WhatsApp"
                store.upsertPerson(.init(displayName: personName, relationship: rel, preferredApp: app))
                return "Remembered: \(personName) (\(rel))"
            }
        }

        // 6. Voice alias ("people mishear Jamie as Jaime", "Jamie is also spelled Jaimie")
        if let aliasPair = capturePair(in: trimmed, pattern: #"([A-Za-z]{2,24})\s+(?:is also spelled|is spelled|nickname is|also called|sounds like)\s+([A-Za-z]{2,24})"#) {
            let primary = capitalized(aliasPair.0)
            let alias = capitalized(aliasPair.1)
            store.upsertPerson(.init(displayName: primary, aliases: [alias]))
            return "Remembered alias: \(alias) → \(primary)"
        }

        // 7. Favorites ("my favorite X is Y", "I love ...")
        if let fav = capture(in: trimmed, patterns: [
            #"(?:^|\b)(?:i love|i really like|my favorite \w+ is)\s+(.{2,45}?)(?:[.!,]|$)"#,
        ]) {
            let cleanFav = fav.trimmingCharacters(in: .whitespaces)
            let skip = ["this", "that", "it", "you", "when", "to see", "how"]
            if !skip.contains(where: { cleanFav.lowercased().hasPrefix($0) }) {
                var p = store.contents.profile
                let existing = p.favorites.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                if !existing.contains(where: { $0.caseInsensitiveCompare(cleanFav) == .orderedSame }) {
                    p.favorites = (existing + [cleanFav]).prefix(8).joined(separator: ", ")
                    store.updateProfile(p)
                    return "Remembered: You love \(cleanFav)"
                }
            }
        }

        // 8. Explicit "remember that ..." fact
        for prefix in ["remember that ", "remember: ", "remember "] where lower.hasPrefix(prefix) {
            let fact = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if fact.count >= 3, store.addFact(fact) {
                return "Remembered: \(String(fact.prefix(40)))"
            }
        }

        return nil
    }

    private static func capture(in text: String, patterns: [String]) -> String? {
        let range = NSRange(text.startIndex..., in: text)
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: text, range: range),
                  m.numberOfRanges >= 2,
                  let r = Range(m.range(at: 1), in: text) else { continue }
            return String(text[r])
        }
        return nil
    }

    private static func capturePair(in text: String, pattern: String) -> (String, String)? {
        let range = NSRange(text.startIndex..., in: text)
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: text, range: range),
              m.numberOfRanges >= 3,
              let r1 = Range(m.range(at: 1), in: text),
              let r2 = Range(m.range(at: 2), in: text) else { return nil }
        return (String(text[r1]), String(text[r2]))
    }

    private static func capitalized(_ s: String) -> String {
        s.split(separator: " ")
            .map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }
            .joined(separator: " ")
    }
}
