import AVFoundation
import Foundation

/// Curated open-source Kokoro-82M voices (Apache 2.0, runs 100% locally via ONNX).
struct KokoroVoiceOption: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let description: String

    static let all: [KokoroVoiceOption] = [
        .init(id: "af_heart", name: "Heart", description: "Warm & melodic · Female (US)"),
        .init(id: "af_bella", name: "Bella", description: "Soft & expressive · Female (US)"),
        .init(id: "af_sky", name: "Sky", description: "Bright & gentle · Female (US)"),
        .init(id: "af_nicole", name: "Nicole", description: "Calm & smooth · Female (US)"),
        .init(id: "bf_emma", name: "Emma", description: "Warm & polished · Female (UK)"),
        .init(id: "bf_isabella", name: "Isabella", description: "Melodic & light · Female (UK)"),
        .init(id: "am_adam", name: "Adam", description: "Natural & clear · Male (US)"),
        .init(id: "am_michael", name: "Michael", description: "Warm & steady · Male (US)"),
        .init(id: "bm_george", name: "George", description: "Refined · Male (UK)"),
    ]
}

/// Manages local open-source Kokoro neural TTS: model download, persistent warm worker,
/// WAV playback with instant barge-in cancellation, and completion callback.
final class NeuralVoiceEngine: NSObject, ObservableObject, AVAudioPlayerDelegate, @unchecked Sendable {
    static let shared = NeuralVoiceEngine()

    static let modelDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".freefall/tts", isDirectory: true)
    static let cacheDir = modelDir.appendingPathComponent("cache", isDirectory: true)
    static let modelFile = modelDir.appendingPathComponent("kokoro-v1.0.int8.onnx")
    static let voicesFile = modelDir.appendingPathComponent("voices-v1.0.bin")

    static let modelURL = URL(string: "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/kokoro-v1.0.int8.onnx")!
    static let voicesURL = URL(string: "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/voices-v1.0.bin")!

    @Published var isInstalled: Bool = false
    @Published var isDownloading: Bool = false
    @Published var downloadStatus: String = ""
    @Published var downloadError: String?

    var onFinishedSpeaking: (() -> Void)?

    private var process: Process?
    private var stdinPipe: Pipe?
    private var stdoutPipe: Pipe?
    private var stdoutBuffer = Data()
    private var workerReady = false
    private let workerQueue = DispatchQueue(label: "ai.matry.kokoro-tts")
    private var player: AVAudioPlayer?
    private var currentFile: URL?
    private var pendingGeneration: UInt64 = 0
    private let lock = NSLock()

    override init() {
        super.init()
        refreshInstalled()
    }

    func refreshInstalled() {
        let ok = FileManager.default.fileExists(atPath: Self.modelFile.path)
            && FileManager.default.fileExists(atPath: Self.voicesFile.path)
        DispatchQueue.main.async { self.isInstalled = ok }
    }

    var isSpeaking: Bool {
        player?.isPlaying == true
    }

    /// Pre-loads the Kokoro ONNX worker and warms cached short human fillers
    /// so the very first spoken reply plays nearly instantaneously (< 20 ms for cached fillers).
    func prewarm(voice: String = "af_heart", speed: Double = 1.02) {
        guard FileManager.default.fileExists(atPath: Self.modelFile.path),
              FileManager.default.fileExists(atPath: Self.voicesFile.path),
              let python = findPython(),
              let script = findScript() else { return }
        let phrases = [
            "Hmm...",
            "Haa, one second.",
            "Uh-huh, let me check.",
            "Okay, on it.",
            "Got it.",
            "Stopped.",
            "All done.",
        ]
        workerQueue.async { [weak self] in
            guard let self, self.ensureWorker(python: python, script: script) else { return }
            try? FileManager.default.createDirectory(at: Self.cacheDir, withIntermediateDirectories: true)
            let clamped = min(1.35, max(0.75, speed))
            for phrase in phrases {
                let target = self.cacheURL(text: phrase, voice: voice, speed: clamped)
                if FileManager.default.fileExists(atPath: target.path) { continue }
                self.synthesizeSync(text: phrase, voice: voice, speed: clamped, outURL: target)
            }
        }
    }

    private func cacheURL(text: String, voice: String, speed: Double) -> URL {
        let key = "\(voice)|\(String(format: "%.2f", speed))|\(text)"
        let hash = UInt64(bitPattern: Int64(key.utf8.reduce(5381) { ($0 &<< 5) &+ $0 &+ Int($1) }))
        return Self.cacheDir.appendingPathComponent("\(hash).wav")
    }

    private func synthesizeSync(text: String, voice: String, speed: Double, outURL: URL) -> Bool {
        let req: [String: Any] = ["text": text, "voice": voice, "speed": speed, "out": outURL.path]
        guard let data = try? JSONSerialization.data(withJSONObject: req),
              var line = String(data: data, encoding: .utf8),
              let writeHandle = stdinPipe?.fileHandleForWriting else { return false }
        line.append("\n")
        writeHandle.write(Data(line.utf8))
        guard let reply = readJSONLine(),
              (reply["ok"] as? Bool) == true,
              FileManager.default.fileExists(atPath: outURL.path) else { return false }
        return true
    }

    // MARK: - Playback

    func speak(_ text: String, voice: String = "af_heart", speed: Double = 1.0, onFallback: @escaping () -> Void, onStarted: (() -> Void)? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        guard FileManager.default.fileExists(atPath: Self.modelFile.path),
              FileManager.default.fileExists(atPath: Self.voicesFile.path),
              let python = findPython(),
              let script = findScript() else {
            onFallback()
            return
        }

        stop()
        lock.lock()
        pendingGeneration &+= 1
        let gen = pendingGeneration
        lock.unlock()

        let clampedSpeed = min(1.35, max(0.75, speed))
        let chosenVoice = voice.isEmpty ? "af_heart" : voice
        let isCacheable = trimmed.count <= 36
        let cached = cacheURL(text: trimmed, voice: chosenVoice, speed: clampedSpeed)

        // Instant playback (< 20 ms) when phrase is already cached!
        if isCacheable && FileManager.default.fileExists(atPath: cached.path) {
            DispatchQueue.main.async {
                guard self.isCurrent(gen) else { return }
                onStarted?()
                self.playWAV(cached, deleteOnFinish: false)
            }
            return
        }

        let outURL = isCacheable
            ? cached
            : URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("matry_tts_\(UUID().uuidString).wav")

        workerQueue.async { [weak self] in
            guard let self else { return }
            if isCacheable {
                try? FileManager.default.createDirectory(at: Self.cacheDir, withIntermediateDirectories: true)
            }
            guard self.ensureWorker(python: python, script: script) else {
                DispatchQueue.main.async {
                    if self.isCurrent(gen) { onFallback() }
                }
                return
            }

            let ok = self.synthesizeSync(text: trimmed, voice: chosenVoice, speed: clampedSpeed, outURL: outURL)
            guard ok else {
                DispatchQueue.main.async { if self.isCurrent(gen) { onFallback() } }
                return
            }

            DispatchQueue.main.async {
                guard self.isCurrent(gen) else {
                    if !isCacheable { try? FileManager.default.removeItem(at: outURL) }
                    return
                }
                onStarted?()
                self.playWAV(outURL, deleteOnFinish: !isCacheable)
            }
        }
    }

    private var deleteCurrentOnFinish = true

    func stop() {
        lock.lock()
        pendingGeneration &+= 1
        lock.unlock()
        DispatchQueue.main.async {
            self.player?.stop()
            self.player = nil
            if self.deleteCurrentOnFinish, let f = self.currentFile {
                try? FileManager.default.removeItem(at: f)
            }
            self.currentFile = nil
        }
    }

    private func isCurrent(_ gen: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return pendingGeneration == gen
    }

    private func playWAV(_ url: URL, deleteOnFinish: Bool = true) {
        do {
            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = self
            p.prepareToPlay()
            currentFile = url
            deleteCurrentOnFinish = deleteOnFinish
            player = p
            p.play()
        } catch {
            if deleteOnFinish { try? FileManager.default.removeItem(at: url) }
            onFinishedSpeaking?()
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        if deleteCurrentOnFinish, let f = currentFile {
            try? FileManager.default.removeItem(at: f)
        }
        currentFile = nil
        self.player = nil
        onFinishedSpeaking?()
    }

    // MARK: - Persistent Python worker

    private func ensureWorker(python: String, script: String) -> Bool {
        if let p = process, p.isRunning, workerReady { return true }
        terminateWorker()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: python)
        p.arguments = ["-u", script]
        let inPipe = Pipe()
        let outPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = FileHandle.nullDevice
        stdoutBuffer.removeAll()
        do {
            try p.run()
        } catch {
            return false
        }
        process = p
        stdinPipe = inPipe
        stdoutPipe = outPipe
        guard let ready = readJSONLine(), (ready["ready"] as? Bool) == true else {
            terminateWorker()
            return false
        }
        workerReady = true
        return true
    }

    private func readJSONLine() -> [String: Any]? {
        guard let fh = stdoutPipe?.fileHandleForReading else { return nil }
        while true {
            if let nl = stdoutBuffer.firstIndex(of: 0x0A) {
                let lineData = stdoutBuffer.subdata(in: 0..<nl)
                stdoutBuffer.removeSubrange(0...nl)
                if let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] {
                    return obj
                }
                continue
            }
            let chunk = fh.availableData
            if chunk.isEmpty { return nil }
            stdoutBuffer.append(chunk)
        }
    }

    private func terminateWorker() {
        workerReady = false
        process?.terminate()
        process = nil
        stdinPipe = nil
        stdoutPipe = nil
        stdoutBuffer.removeAll()
    }

    private func brainHint() -> [String: String]? {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        guard let url = appSupport?.appendingPathComponent("Freefall/brain.json"),
              let data = try? Data(contentsOf: url),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
            return nil
        }
        return dict
    }

    private func findPython() -> String? {
        let cwd = FileManager.default.currentDirectoryPath
        var candidates: [String] = []
        if let res = Bundle.main.resourceURL {
            candidates.append(res.appendingPathComponent("brain/python/bin/python3").path)
            candidates.append(res.appendingPathComponent("brain/venv/bin/python").path)
        }
        if let py = brainHint()?["python"] {
            candidates.append(py)
        }
        candidates.append("\(cwd)/.venv/bin/python")
        candidates.append(
            Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(".venv/bin/python").path
        )
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private func findScript() -> String? {
        let cwd = FileManager.default.currentDirectoryPath
        var candidates: [String] = []
        if let root = brainHint()?["root"] {
            candidates.append("\(root)/src/freefall/audio/kokoro_tts.py")
        }
        candidates.append("\(cwd)/src/freefall/audio/kokoro_tts.py")
        candidates.append(
            Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("src/freefall/audio/kokoro_tts.py").path
        )
        return candidates.first { FileManager.default.fileExists(atPath: $0) }
    }

    // MARK: - One-click download for Settings > Voice

    func downloadModel() {
        guard !isDownloading else { return }
        DispatchQueue.main.async {
            self.isDownloading = true
            self.downloadError = nil
            self.downloadStatus = "Downloading voice model (1/2)..."
        }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try FileManager.default.createDirectory(at: Self.modelDir, withIntermediateDirectories: true)
                try Self.downloadFile(from: Self.modelURL, to: Self.modelFile)
                DispatchQueue.main.async { self.downloadStatus = "Downloading voice library (2/2)..." }
                try Self.downloadFile(from: Self.voicesURL, to: Self.voicesFile)
                DispatchQueue.main.async {
                    self.isDownloading = false
                    self.isInstalled = true
                    self.downloadStatus = "Ready"
                }
            } catch {
                DispatchQueue.main.async {
                    self.isDownloading = false
                    self.downloadStatus = ""
                    self.downloadError = "Download failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private static func downloadFile(from url: URL, to destination: URL) throws {
        let sem = DispatchSemaphore(value: 0)
        var capturedError: Error?
        var tempLocation: URL?
        let task = URLSession.shared.downloadTask(with: url) { tmp, response, err in
            defer { sem.signal() }
            if let err { capturedError = err; return }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                capturedError = NSError(domain: "MatryTTS", code: http.statusCode,
                                        userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
                return
            }
            guard let tmp else { return }
            let staging = destination.appendingPathExtension("part")
            try? FileManager.default.removeItem(at: staging)
            do {
                try FileManager.default.copyItem(at: tmp, to: staging)
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: staging, to: destination)
                tempLocation = destination
            } catch {
                capturedError = error
            }
        }
        task.resume()
        sem.wait()
        if let capturedError { throw capturedError }
        if tempLocation == nil {
            throw NSError(domain: "MatryTTS", code: -1, userInfo: [NSLocalizedDescriptionKey: "Empty download"])
        }
    }
}
