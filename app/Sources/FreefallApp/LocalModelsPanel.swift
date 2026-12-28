import Foundation
import FreefallClient
import FreefallCore
import SwiftUI

/// Free local vision models that run offline on this Mac via Ollama.
struct FreeLocalModel: Identifiable, Equatable {
    let id: String
    let label: String
    let size: String
    let note: String
    var recommended: Bool = false

    static let catalog: [FreeLocalModel] = [
        FreeLocalModel(
            id: "qwen3-vl:4b-instruct",
            label: "Qwen3 VL 4B",
            size: "3.3 GB",
            note: "Best balance · reads screens & acts fast",
            recommended: true
        ),
        FreeLocalModel(
            id: "qwen2.5vl:3b",
            label: "Qwen2.5 VL 3B",
            size: "2.5 GB",
            note: "Fast & light · great for 8 GB Macs"
        ),
        FreeLocalModel(
            id: "gemma3:4b",
            label: "Gemma 3 4B",
            size: "3.3 GB",
            note: "Google open vision model · free & local"
        ),
        FreeLocalModel(
            id: "llama3.2-vision:11b",
            label: "Llama 3.2 Vision 11B",
            size: "7.9 GB",
            note: "Higher accuracy · best for 16 GB+ Macs"
        ),
    ]
}

/// Manages checking, starting Ollama, and one-click downloading free local models.
@MainActor
final class LocalModelManager: ObservableObject {
    @Published var installed: Set<String> = []
    @Published var ollamaAvailable = false
    @Published var checking = false
    @Published var downloadingModel: String?
    @Published var statusMessage: String?
    @Published var errorMessage: String?
    @Published var searchResults: [FreeLocalModel] = []
    @Published var searching = false
    private var searchTask: Task<Void, Never>?

    /// Live-searches the public Ollama library (https://ollama.com/search?q=...)
    /// so users can discover and one-click download ANY free open model.
    func searchOnline(_ query: String) {
        searchTask?.cancel()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            searchResults = []
            searching = false
            return
        }
        searching = true
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return }
            let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q
            guard let url = URL(string: "https://ollama.com/search?q=\(encoded)") else {
                self.searching = false
                return
            }
            var req = URLRequest(url: url)
            req.timeoutInterval = 8
            req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                if Task.isCancelled { return }
                guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                      let html = String(data: data, encoding: .utf8) else {
                    self.searching = false
                    return
                }
                let parsed = Self.parseSearchHTML(html)
                self.searchResults = parsed
            } catch {
                if !Task.isCancelled { self.searchResults = [] }
            }
            self.searching = false
        }
    }

    nonisolated private static func parseSearchHTML(_ html: String) -> [FreeLocalModel] {
        guard let regex = try? NSRegularExpression(pattern: #"href="/library/([a-zA-Z0-9._-]+)""#) else { return [] }
        let ns = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        var seen = Set<String>()
        var out: [FreeLocalModel] = []
        for m in matches {
            let name = ns.substring(with: m.range(at: 1))
            if seen.insert(name).inserted {
                out.append(FreeLocalModel(id: name, label: name, size: "Online", note: "Free model from Ollama library"))
                if out.count >= 12 { break }
            }
        }
        return out
    }

    nonisolated private static let ollamaPaths = [
        "/opt/homebrew/bin/ollama",
        "/usr/local/bin/ollama",
        "/Applications/Ollama.app/Contents/Resources/ollama",
    ]

    nonisolated static func findOllama() -> String? {
        let fm = FileManager.default
        let userApp = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Ollama.app/Contents/Resources/ollama").path
        for p in ollamaPaths + [userApp] where fm.isExecutableFile(atPath: p) { return p }
        return nil
    }

    func refresh() {
        checking = true
        errorMessage = nil
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let bin = Self.findOllama()
            let tags = Self.listInstalledModels(ollama: bin)
            DispatchQueue.main.async {
                guard let self else { return }
                self.ollamaAvailable = (bin != nil)
                self.installed = tags
                self.checking = false
            }
        }
    }

    func downloadAndUse(_ model: FreeLocalModel, state: AppState) {
        guard downloadingModel == nil else { return }
        downloadingModel = model.id
        errorMessage = nil
        statusMessage = ollamaAvailable ? "Starting download for \(model.label)…" : "Setting up Ollama automatically…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let fm = FileManager.default

            // 1. Ensure Ollama is installed (Homebrew if available, else direct official macOS app download).
            var ollamaBin = Self.findOllama()
            if ollamaBin == nil {
                var installedOk = false
                if let brew = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first(where: { fm.isExecutableFile(atPath: $0) }) {
                    DispatchQueue.main.async {
                        self.statusMessage = "Installing Ollama via Homebrew…"
                    }
                    installedOk = Self.runSync(brew, ["install", "ollama"], timeout: 240)
                } else {
                    DispatchQueue.main.async {
                        self.statusMessage = "Downloading Ollama for macOS…"
                    }
                    installedOk = Self.installOllamaAppDirect()
                }
                if !installedOk || Self.findOllama() == nil {
                    DispatchQueue.main.async {
                        self.downloadingModel = nil
                        self.statusMessage = nil
                        self.errorMessage = "Could not set up Ollama automatically. Please install Ollama from ollama.com, then click Download & Use again."
                    }
                    return
                }
                ollamaBin = Self.findOllama()
            }

            guard let bin = ollamaBin else { return }

            // 2. Make sure the local Ollama server is running.
            if !Self.isOllamaServerUp() {
                DispatchQueue.main.async {
                    self.ollamaAvailable = true
                    self.statusMessage = "Starting local Ollama engine…"
                }
                Self.startOllamaServer(bin)
                // Wait up to 12 seconds for it to listen.
                for _ in 0..<24 {
                    if Self.isOllamaServerUp() { break }
                    Thread.sleep(forTimeInterval: 0.5)
                }
            }

            // 3. Pull the model automatically.
            DispatchQueue.main.async {
                self.ollamaAvailable = true
                self.statusMessage = "Downloading \(model.label) (\(model.size))…"
            }

            let (ok, lastError) = Self.pullModel(bin: bin, model: model.id) { line in
                DispatchQueue.main.async {
                    if !line.isEmpty { self.statusMessage = line }
                }
            }

            let updated = Self.listInstalledModels(ollama: bin)
            let modelID = model.id
            DispatchQueue.main.async { [weak self, weak state] in
                guard let self else { return }
                self.installed = updated
                self.downloadingModel = nil
                if ok {
                    self.statusMessage = nil
                    state?.provider = "Local"
                    state?.model = modelID
                    state?.brainSettingsChanged()
                } else {
                    self.statusMessage = nil
                    if let err = lastError, err.lowercased().contains("file does not exist") || err.lowercased().contains("not found") {
                        self.errorMessage = "Model '\(model.id)' was not found in Ollama. Use a tag with a colon like 'qwen4:35b-a3b'."
                    } else if let err = lastError, !err.isEmpty {
                        self.errorMessage = "Couldn't download \(model.label): \(err)"
                    } else {
                        self.errorMessage = "Couldn't download \(model.label). Check the model name and your internet connection."
                    }
                }
            }
        }
    }

    /// Downloads the official Ollama.app archive straight into /Applications
    /// (works on any fresh Mac with zero Homebrew and zero Terminal setup).
    nonisolated private static func installOllamaAppDirect() -> Bool {
        let fm = FileManager.default
        let tmpZip = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Ollama-darwin-\(ProcessInfo.processInfo.processIdentifier).zip")
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Ollama-unzip-\(ProcessInfo.processInfo.processIdentifier)")
        defer {
            try? fm.removeItem(at: tmpZip)
            try? fm.removeItem(at: tmpDir)
        }
        try? fm.removeItem(at: tmpZip)
        try? fm.removeItem(at: tmpDir)
        try? fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        guard runSync("/usr/bin/curl", ["-fsSL", "https://ollama.com/download/Ollama-darwin.zip", "-o", tmpZip.path], timeout: 240) else {
            return false
        }
        guard runSync("/usr/bin/ditto", ["-x", "-k", tmpZip.path, tmpDir.path], timeout: 120) else {
            return false
        }
        let extractedApp = tmpDir.appendingPathComponent("Ollama.app")
        guard fm.fileExists(atPath: extractedApp.path) else { return false }

        let targetApp = URL(fileURLWithPath: "/Applications/Ollama.app")
        do {
            if fm.fileExists(atPath: targetApp.path) {
                try fm.removeItem(at: targetApp)
            }
            try fm.moveItem(at: extractedApp, to: targetApp)
        } catch {
            // Fallback to ~/Applications if /Applications is not writable.
            let userApps = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
            try? fm.createDirectory(at: userApps, withIntermediateDirectories: true)
            let userTarget = userApps.appendingPathComponent("Ollama.app")
            try? fm.removeItem(at: userTarget)
            guard (try? fm.moveItem(at: extractedApp, to: userTarget)) != nil else { return false }
        }
        return findOllama() != nil
    }

    nonisolated private static func isOllamaServerUp() -> Bool {
        guard let url = URL(string: "http://127.0.0.1:11434/api/tags") else { return false }
        var req = URLRequest(url: url)
        req.timeoutInterval = 1.0
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            if let http = resp as? HTTPURLResponse, http.statusCode == 200 { ok = true }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 1.5)
        return ok
    }

    nonisolated private static func startOllamaServer(_ bin: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["serve"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        try? p.run()
    }

    nonisolated private static func listInstalledModels(ollama bin: String?) -> Set<String> {
        // Fast path: query local Ollama HTTP API.
        if let url = URL(string: "http://127.0.0.1:11434/api/tags") {
            var req = URLRequest(url: url)
            req.timeoutInterval = 1.5
            let sem = DispatchSemaphore(value: 0)
            var found = Set<String>()
            var gotResponse = false
            URLSession.shared.dataTask(with: req) { data, resp, _ in
                if let http = resp as? HTTPURLResponse, http.statusCode == 200,
                   let data,
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let models = obj["models"] as? [[String: Any]] {
                    gotResponse = true
                    for m in models {
                        if let name = m["name"] as? String {
                            found.insert(name)
                            if name.hasSuffix(":latest") {
                                found.insert(String(name.dropLast(":latest".count)))
                            }
                        }
                    }
                }
                sem.signal()
            }.resume()
            _ = sem.wait(timeout: .now() + 2.0)
            if gotResponse { return found }
        }

        // Fallback: run `ollama list`.
        guard let bin else { return [] }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["list"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
            let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            var set = Set<String>()
            for line in text.split(separator: "\n").dropFirst() {
                if let first = line.split(whereSeparator: { $0.isWhitespace }).first {
                    set.insert(String(first))
                }
            }
            return set
        } catch {
            return []
        }
    }

    nonisolated private static func runSync(_ exe: String, _ args: [String], timeout: TimeInterval) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do {
            try p.run()
            let deadline = Date().addingTimeInterval(timeout)
            while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
            if p.isRunning { p.terminate(); return false }
            return p.terminationStatus == 0
        } catch {
            return false
        }
    }

    nonisolated private static func pullModel(bin: String, model: String, onProgress: @escaping @Sendable (String) -> Void) -> (Bool, String?) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["pull", model]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        p.standardInput = FileHandle.nullDevice

        let lock = NSLock()
        var lastLine: String?

        out.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
            let clean = chunk
                .replacingOccurrences(of: #"\x1B\[[0-9;?]*[A-Za-z]"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "\r", with: "\n")
            if let last = clean.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }).last(where: { !$0.isEmpty }) {
                lock.lock()
                lastLine = last
                lock.unlock()
                onProgress(String(last.prefix(64)))
            }
        }

        do {
            try p.run()
            p.waitUntilExit()
            out.fileHandleForReading.readabilityHandler = nil
            lock.lock()
            let err = lastLine
            lock.unlock()
            return (p.terminationStatus == 0, err)
        } catch {
            out.fileHandleForReading.readabilityHandler = nil
            return (false, error.localizedDescription)
        }
    }
}

/// One-click list of free local Ollama models + manual search & custom pull,
/// shown inside Settings when Local is picked.
struct LocalModelsPanel: View {
    @ObservedObject var state: AppState
    @StateObject private var manager = LocalModelManager()
    @ViewState private var searchText = ""
    @FocusState private var searchFocused: Bool
    @AppStorage("localMTP") private var mtpEnabled = true

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var displayedModels: [FreeLocalModel] {
        // When searching, show matching curated/installed + LIVE Ollama library results.
        let curatedIDs = Set(FreeLocalModel.catalog.map { $0.id })
        let extras = manager.installed
            .filter { !curatedIDs.contains($0) }
            .sorted()
            .map { FreeLocalModel(id: $0, label: $0, size: "Installed", note: "Custom Ollama model on this Mac") }
        let localAll = FreeLocalModel.catalog + extras
        guard !trimmedQuery.isEmpty else { return localAll }

        let q = trimmedQuery.lowercased()
        var matches = localAll.filter {
            $0.label.lowercased().contains(q)
                || $0.id.lowercased().contains(q)
                || $0.note.lowercased().contains(q)
        }
        var seen = Set(matches.map { $0.id.lowercased() })
        for r in manager.searchResults {
            if seen.insert(r.id.lowercased()).inserted {
                matches.append(r)
            }
        }
        return matches
    }

    private var hasExactMatch: Bool {
        let q = trimmedQuery.lowercased()
        return displayedModels.contains { $0.id.lowercased() == q || $0.label.lowercased() == q }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Free local models (no API key)")
                    .font(T.label)
                    .foregroundStyle(P.ink)
                Spacer()
                if manager.checking {
                    ProgressView().controlSize(.mini)
                } else {
                    Button("Refresh") { manager.refresh() }
                        .buttonStyle(LinkButton())
                }
            }

            // Single-line, click-anywhere live search bar (works reliably inside macOS grouped Form).
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(searchFocused ? P.canopy : P.ink3)
                TextField("", text: $searchText, prompt: Text("Search models (e.g. vision, llava, qwen)"))
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .font(.system(.subheadline))
                    .foregroundStyle(P.ink)
                    .multilineTextAlignment(.leading)
                    .environment(\.layoutDirection, .leftToRight)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .focused($searchFocused)
                    .onChange(of: searchText) { _, newValue in
                        manager.searchOnline(newValue)
                    }
                    .onSubmit {
                        manager.searchOnline(searchText)
                    }
                if manager.searching {
                    ProgressView().controlSize(.mini)
                } else if !trimmedQuery.isEmpty {
                    Button {
                        searchText = ""
                        manager.searchResults = []
                        searchFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(P.ink3)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .contentShape(Capsule())
            .onTapGesture { searchFocused = true }
            .safariSearchGlass(in: Capsule(), focused: searchFocused)

            // MTP (Multi-Token Prediction) toggle for supported local models.
            Toggle(isOn: $mtpEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Multi-Token Prediction (MTP)")
                        .font(.system(.subheadline, weight: .medium))
                        .foregroundStyle(P.ink)
                    Text("Speeds up supported local models (like Qwen4) via speculative drafting without changing output quality. Best when the model fits in RAM.")
                        .font(T.caption)
                        .foregroundStyle(P.ink2)
                }
            }
            .padding(.vertical, 2)
            .onChange(of: mtpEnabled) { _, _ in
                if state.provider == "Local" {
                    state.brainSettingsChanged()
                }
            }

            if let msg = manager.statusMessage {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(msg)
                        .font(T.callout)
                        .foregroundStyle(P.ink2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.vertical, 2)
            }

            if let err = manager.errorMessage {
                Text(err)
                    .font(T.callout)
                    .foregroundStyle(P.cutaway)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Custom manual pull row when the user types a model not listed below.
            if !trimmedQuery.isEmpty && !hasExactMatch {
                let custom = FreeLocalModel(id: trimmedQuery, label: trimmedQuery, size: "", note: "Pull custom model from Ollama library")
                modelRow(custom, isInstalled: manager.installed.contains(custom.id), isActive: state.provider == "Local" && state.model == custom.id)
            }

            ForEach(displayedModels) { m in
                let isInstalled = manager.installed.contains(m.id)
                let isActive = state.provider == "Local" && state.model == m.id
                modelRow(m, isInstalled: isInstalled, isActive: isActive)
            }
        }
        .padding(.top, 4)
        .onAppear { manager.refresh() }
    }

    @ViewBuilder
    private func modelRow(_ m: FreeLocalModel, isInstalled: Bool, isActive: Bool) -> some View {
        let isDownloading = manager.downloadingModel == m.id
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(m.label)
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(P.ink)
                    if m.recommended {
                        Text("Best")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(P.canopy)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(P.canopySoft))
                    }
                    if !m.size.isEmpty {
                        Text(m.size)
                            .font(T.caption)
                            .foregroundStyle(P.ink3)
                    }
                }
                Text(m.note)
                    .font(T.caption)
                    .foregroundStyle(P.ink2)
            }
            Spacer(minLength: 6)

            if isDownloading {
                ProgressView().controlSize(.small)
            } else if isActive && isInstalled {
                Label("Active", systemImage: "checkmark.circle.fill")
                    .font(.system(.caption, weight: .semibold))
                    .foregroundStyle(P.landed)
            } else if isInstalled {
                Button("Use") {
                    state.provider = "Local"
                    state.model = m.id
                    state.brainSettingsChanged()
                }
                .buttonStyle(SecondaryButton())
            } else {
                Button("Download & Use") {
                    manager.downloadAndUse(m, state: state)
                }
                .buttonStyle(PrimaryButton())
                .disabled(manager.downloadingModel != nil)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isActive ? P.canopySoft : Color.primary.opacity(0.03))
        )
    }
}
