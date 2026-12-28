import Foundation

/// A local, private personal memory for Matry (profile, friends/contacts,
/// learned facts, preferences, and recent tasks).
///
/// Stored only in `~/.freefall/memory.json` (folder 0700, file 0600). It
/// leaves the Mac only inside the prompt sent to the model the user chose
/// (`memory.set`, PROTOCOL.md). Fully viewable, editable, and clearable in Settings.
public final class MemoryStore {
    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        public var text: String
        public var at: Date
        public var id: String { "\(at.timeIntervalSince1970)|\(text)" }
        public init(text: String, at: Date) {
            self.text = text
            self.at = at
        }
    }

    public enum PersonaTone: String, Codable, CaseIterable, Equatable, Sendable, Identifiable {
        case warm
        case playful
        case calm

        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .warm: return "Warm & caring"
            case .playful: return "Playful & witty"
            case .calm: return "Calm & concise"
            }
        }
    }

    public struct Profile: Codable, Equatable, Sendable {
        public var name: String = ""
        public var callMe: String = ""
        public var profession: String = ""
        public var doingNow: String = ""
        public var favorites: String = ""
        public var tone: PersonaTone = .warm
        public var empathyEnabled: Bool = true
        public var autoLearnEnabled: Bool = true

        public init(
            name: String = "",
            callMe: String = "",
            profession: String = "",
            doingNow: String = "",
            favorites: String = "",
            tone: PersonaTone = .warm,
            empathyEnabled: Bool = true,
            autoLearnEnabled: Bool = true
        ) {
            self.name = name
            self.callMe = callMe
            self.profession = profession
            self.doingNow = doingNow
            self.favorites = favorites
            self.tone = tone
            self.empathyEnabled = empathyEnabled
            self.autoLearnEnabled = autoLearnEnabled
        }

        public var preferredAddress: String {
            let c = callMe.trimmingCharacters(in: .whitespacesAndNewlines)
            if !c.isEmpty { return c }
            return name.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        public var isBlank: Bool {
            name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && callMe.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && profession.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && doingNow.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && favorites.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        enum CodingKeys: String, CodingKey {
            case name, callMe, profession, doingNow, favorites, tone, empathyEnabled, autoLearnEnabled
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
            callMe = (try? c.decodeIfPresent(String.self, forKey: .callMe)) ?? ""
            profession = (try? c.decodeIfPresent(String.self, forKey: .profession)) ?? ""
            doingNow = (try? c.decodeIfPresent(String.self, forKey: .doingNow)) ?? ""
            favorites = (try? c.decodeIfPresent(String.self, forKey: .favorites)) ?? ""
            tone = (try? c.decodeIfPresent(PersonaTone.self, forKey: .tone)) ?? .warm
            empathyEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .empathyEnabled)) ?? true
            autoLearnEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .autoLearnEnabled)) ?? true
        }
    }

    public struct Person: Codable, Equatable, Sendable, Identifiable {
        public var id: UUID
        public var displayName: String
        public var relationship: String
        public var aliases: [String]
        public var preferredApp: String
        public var notes: String

        public init(
            id: UUID = UUID(),
            displayName: String,
            relationship: String = "Friend",
            aliases: [String] = [],
            preferredApp: String = "WhatsApp",
            notes: String = ""
        ) {
            self.id = id
            self.displayName = displayName
            self.relationship = relationship
            self.aliases = aliases
            self.preferredApp = preferredApp
            self.notes = notes
        }
    }

    public struct Contents: Codable, Equatable, Sendable {
        public var version = 2
        public var profile = Profile()
        public var people: [Person] = []
        public var facts: [Entry] = []
        public var tasks: [Entry] = []
        public var preferences: [Entry] = []

        public init() {}

        public var isEmpty: Bool {
            profile.isBlank && people.isEmpty && facts.isEmpty && tasks.isEmpty && preferences.isEmpty
        }

        enum CodingKeys: String, CodingKey {
            case version, profile, people, facts, tasks, preferences
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
            profile = (try? c.decodeIfPresent(Profile.self, forKey: .profile)) ?? Profile()
            people = (try? c.decodeIfPresent([Person].self, forKey: .people)) ?? []
            facts = (try? c.decodeIfPresent([Entry].self, forKey: .facts)) ?? []
            tasks = (try? c.decodeIfPresent([Entry].self, forKey: .tasks)) ?? []
            preferences = (try? c.decodeIfPresent([Entry].self, forKey: .preferences)) ?? []
            version = 2
        }
    }

    public static let maxTasks = 12
    public static let maxPreferences = 16
    public static let maxFacts = 40
    public static let maxPeople = 40
    public static let maxEntryChars = 200
    public static let maxContextChars = 3_200

    public let directory: URL
    public var url: URL { directory.appendingPathComponent("memory.json") }
    public private(set) var contents = Contents()

    public static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".freefall")
    }

    public init(directory: URL = MemoryStore.defaultDirectory) {
        self.directory = directory
        contents = load()
    }

    public func load() -> Contents {
        guard let d = try? Data(contentsOf: url) else { return Contents() }
        return (try? JSONDecoder.memory.decode(Contents.self, from: d)) ?? Contents()
    }

    public func reload() {
        contents = load()
    }

    // MARK: - Profile & People CRUD

    public func updateProfile(_ profile: Profile) {
        contents.profile = Profile(
            name: Self.clean(profile.name) ?? "",
            callMe: Self.clean(profile.callMe) ?? "",
            profession: Self.clean(profile.profession) ?? "",
            doingNow: Self.clean(profile.doingNow) ?? "",
            favorites: Self.clean(profile.favorites) ?? "",
            tone: profile.tone,
            empathyEnabled: profile.empathyEnabled,
            autoLearnEnabled: profile.autoLearnEnabled
        )
        try? save()
    }

    @discardableResult
    public func upsertPerson(_ person: Person) -> Person? {
        guard let cleanName = Self.clean(person.displayName), !cleanName.isEmpty else { return nil }
        let cleanedAliases = Array(Set(
            person.aliases.compactMap { Self.clean($0) }
                .filter { $0.caseInsensitiveCompare(cleanName) != .orderedSame }
        )).sorted()
        let cleaned = Person(
            id: person.id,
            displayName: cleanName,
            relationship: Self.clean(person.relationship) ?? "Friend",
            aliases: cleanedAliases,
            preferredApp: Self.clean(person.preferredApp) ?? "WhatsApp",
            notes: Self.clean(person.notes) ?? ""
        )
        if let idx = contents.people.firstIndex(where: {
            $0.id == cleaned.id || $0.displayName.caseInsensitiveCompare(cleanName) == .orderedSame
        }) {
            // Merge aliases when updating by name.
            let mergedAliases = Array(Set(contents.people[idx].aliases + cleaned.aliases)
                .filter { $0.caseInsensitiveCompare(cleanName) != .orderedSame })
                .sorted()
            var updated = cleaned
            updated.id = contents.people[idx].id
            updated.aliases = mergedAliases
            contents.people[idx] = updated
        } else {
            contents.people.insert(cleaned, at: 0)
            contents.people = Array(contents.people.prefix(Self.maxPeople))
        }
        try? save()
        return cleaned
    }

    public func removePerson(id: UUID) {
        contents.people.removeAll { $0.id == id }
        try? save()
    }

    public func addFact(_ raw: String, at now: Date = Date()) -> Bool {
        guard let cleaned = Self.clean(raw) else { return false }
        let existed = contents.facts.contains { $0.text.caseInsensitiveCompare(cleaned) == .orderedSame }
        contents.facts.removeAll { $0.text.caseInsensitiveCompare(cleaned) == .orderedSame }
        contents.facts.insert(Entry(text: cleaned, at: now), at: 0)
        contents.facts = Array(contents.facts.prefix(Self.maxFacts))
        try? save()
        return !existed
    }

    public func removeFact(_ entry: Entry) {
        contents.facts.removeAll { $0.id == entry.id || $0.text.caseInsensitiveCompare(entry.text) == .orderedSame }
        try? save()
    }

    public func removePreference(_ entry: Entry) {
        contents.preferences.removeAll { $0.id == entry.id || $0.text.caseInsensitiveCompare(entry.text) == .orderedSame }
        try? save()
    }

    /// Record a task the user asked for, plus the preference it states, if any.
    public func record(task: String, at now: Date = Date()) {
        guard let t = Self.clean(task) else { return }
        contents.tasks.removeAll { $0.text.caseInsensitiveCompare(t) == .orderedSame }
        contents.tasks.insert(Entry(text: t, at: now), at: 0)
        contents.tasks = Array(contents.tasks.prefix(Self.maxTasks))
        if let p = Self.statedPreference(in: task).flatMap(Self.clean) {
            contents.preferences.removeAll { $0.text.caseInsensitiveCompare(p) == .orderedSame }
            contents.preferences.insert(Entry(text: p, at: now), at: 0)
            contents.preferences = Array(contents.preferences.prefix(Self.maxPreferences))
        }
        try? save()
    }

    /// Fuzzy-resolve known friends/contacts inside a spoken command so STT typos
    /// like "Jaime" or "Jaimie" map cleanly to "Jamie" (and hint preferred app).
    public func resolvePeople(in text: String) -> (rewritten: String, matched: [Person]) {
        guard !contents.people.isEmpty else { return (text, []) }
        var result = text
        var matched: [Person] = []
        for p in contents.people {
            var didMatch = false
            // Replace exact alias occurrences (case-insensitive word boundaries).
            for alias in p.aliases where alias.count >= 2 {
                let pattern = "\\b\(NSRegularExpression.escapedPattern(for: alias))\\b"
                if let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                    let range = NSRange(result.startIndex..., in: result)
                    if re.firstMatch(in: result, range: range) != nil {
                        result = re.stringByReplacingMatches(in: result, range: range, withTemplate: p.displayName)
                        didMatch = true
                    }
                }
            }
            if !didMatch {
                // Check exact displayName match.
                let pattern = "\\b\(NSRegularExpression.escapedPattern(for: p.displayName))\\b"
                if let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                    let range = NSRange(result.startIndex..., in: result)
                    if re.firstMatch(in: result, range: range) != nil {
                        didMatch = true
                    }
                }
            }
            if !didMatch {
                // Check small Levenshtein distance (<= 2 for names >= 4 chars) against each word.
                let tokens = result.split(whereSeparator: { !$0.isLetter })
                for tok in tokens {
                    let word = String(tok)
                    guard word.count >= 4, p.displayName.count >= 4 else { continue }
                    let dist = Self.levenshtein(word.lowercased(), p.displayName.lowercased())
                    let maxDist = p.displayName.count >= 6 ? 2 : 1
                    if dist > 0 && dist <= maxDist {
                        let pattern = "\\b\(NSRegularExpression.escapedPattern(for: word))\\b"
                        if let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                            let range = NSRange(result.startIndex..., in: result)
                            result = re.stringByReplacingMatches(in: result, range: range, withTemplate: p.displayName)
                            didMatch = true
                            break
                        }
                    }
                }
            }
            if didMatch { matched.append(p) }
        }
        return (result, matched)
    }

    public func clear() throws {
        contents = Contents()
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    /// Write with 0600 in a 0700 folder; refuses a folder another user owns or can write.
    public func save() throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let attrs = try fm.attributesOfItem(atPath: directory.path)
        let owner = (attrs[.ownerAccountID] as? NSNumber)?.uint32Value
        let mode = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        guard owner == getuid(), mode & 0o022 == 0 else { throw MemoryError.folderNotPrivate }
        let data = try JSONEncoder.memory.encode(contents)
        let tmp = directory.appendingPathComponent(".memory.json.tmp")
        try? fm.removeItem(at: tmp)
        guard fm.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw MemoryError.writeFailed
        }
        if fm.fileExists(atPath: url.path) {
            _ = try fm.replaceItemAt(url, withItemAt: tmp)
        } else {
            try fm.moveItem(at: tmp, to: url)
        }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// The short structured context sent to the planner, Q&A, and Live Call ("" when empty).
    public func context() -> String { Self.context(contents) }

    public static func context(_ c: Contents) -> String {
        guard !c.isEmpty else { return "" }
        var lines: [String] = []
        let p = c.profile
        if !p.isBlank {
            var parts: [String] = []
            if !p.name.isEmpty { parts.append("Name: \(p.name)") }
            if !p.callMe.isEmpty { parts.append("Call them: \(p.callMe)") }
            if !p.profession.isEmpty { parts.append("Profession: \(p.profession)") }
            if !p.doingNow.isEmpty { parts.append("Currently working on: \(p.doingNow)") }
            if !p.favorites.isEmpty { parts.append("Favorites: \(p.favorites)") }
            parts.append("Preferred tone: \(p.tone.rawValue)")
            lines.append("About the user: " + parts.joined(separator: " | "))
        }
        if !c.people.isEmpty {
            let formatted = c.people.prefix(16).map { person -> String in
                var item = person.displayName
                if !person.relationship.isEmpty { item += " (\(person.relationship))" }
                if !person.preferredApp.isEmpty { item += " via \(person.preferredApp)" }
                if !person.aliases.isEmpty { item += " [aliases: \(person.aliases.joined(separator: ", "))]" }
                if !person.notes.isEmpty { item += " - \(person.notes)" }
                return item
            }
            lines.append("Known people & friends: " + formatted.joined(separator: " | "))
        }
        if !c.facts.isEmpty {
            lines.append("Personal facts: " + c.facts.prefix(20).map(\.text).joined(separator: " | "))
        }
        if !c.preferences.isEmpty {
            lines.append("Stated preferences: " + c.preferences.map(\.text).joined(separator: " | "))
        }
        if !c.tasks.isEmpty {
            lines.append("Recent tasks (newest first): " + c.tasks.prefix(8).map(\.text).joined(separator: " | "))
        }
        return lines.joined(separator: "\n").prefixScalars(maxContextChars)
    }

    /// "Remember that I use Arc", "I prefer dark mode", "always reply in French".
    public static func statedPreference(in text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = t.lowercased()
        for p in ["remember that ", "remember: ", "remember "] where lower.hasPrefix(p) {
            return String(t.dropFirst(p.count))
        }
        for p in ["i prefer ", "i always ", "i never ", "i like ", "i use ", "i love ", "call me ", "always ", "never ", "my name is "]
        where lower.hasPrefix(p) {
            return t
        }
        return nil
    }

    /// One line, capped, with anything that looks like a key or password dropped.
    public static func clean(_ text: String) -> String? {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init).filter { !looksSecret($0) }
        let lower = text.lowercased()
        if ["password", "passcode", "api key", "secret", "token", "otp", "cvv", "credit card"].contains(where: lower.contains) {
            return nil
        }
        let t = words.joined(separator: " ")
        guard !t.isEmpty else { return nil }
        return String(t.prefix(maxEntryChars))
    }

    static func looksSecret(_ w: String) -> Bool {
        let core = w.trimmingCharacters(in: .punctuationCharacters)
        guard core.count >= 20 else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./+="))
        guard core.unicodeScalars.allSatisfy(allowed.contains) else { return false }
        return core.contains(where: \.isNumber) && core.contains(where: \.isLetter)
    }

    static func levenshtein(_ a: String, _ b: String) -> Int {
        let s = Array(a), t = Array(b)
        if s.isEmpty { return t.count }
        if t.isEmpty { return s.count }
        var prev = Array(0...t.count)
        for i in 1...s.count {
            var curr = [i] + Array(repeating: 0, count: t.count)
            for j in 1...t.count {
                let cost = s[i - 1] == t[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
            }
            prev = curr
        }
        return prev[t.count]
    }
}

public enum MemoryError: Error, Equatable { case folderNotPrivate, writeFailed }

/// Which task updates go into memory: only tasks the user started (typed,
/// spoken or re-activated), when they become active, with memory on and
/// outside the first-run dry run.
public enum MemoryPolicy {
    public static func remembers(_ t: TaskUpdated, memoryOn: Bool, firstRun: Bool) -> Bool {
        memoryOn && !firstRun && t.startedByUser && t.state == "active"
    }
}

extension JSONEncoder {
    static var memory: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}

extension JSONDecoder {
    static var memory: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
