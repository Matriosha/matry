import AVFoundation
import Foundation
import Testing
@testable import FreefallClient

/// Spoken replies: the on-device voice renders real audio for a `say` line.
/// Rendered to buffers with AVSpeechSynthesizer.write, never played.
/// FREEFALL_REPLY_WAV=<path> also writes the audio to a WAV there, so a
/// speech-to-text check can compare it with the reply text (README: Voice that stays on your Mac).
@Suite struct SpokenReplyTests {
    static let reply = "I typed hello"

    private final class RenderGate: @unchecked Sendable {
        let lock = NSLock()
        var finished = false  // accessed only with lock held
    }

    /// Renders `u` and returns (frames, sample rate, peak 0...1).
    static func render(_ u: AVSpeechUtterance, to path: String?) async -> (frames: Int, rate: Double, peak: Float) {
        let synth = AVSpeechSynthesizer()
        // Keep the synthesizer alive until the final buffer callback.
        defer { withExtendedLifetime(synth) {} }
        var frames = 0, rate = 0.0
        var peak: Float = 0
        var file: AVAudioFile?
        let completed = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            let gate = RenderGate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 15) {
                gate.lock.lock()
                defer { gate.lock.unlock() }
                guard !gate.finished else { return }
                gate.finished = true
                done.resume(returning: false)
            }
            synth.write(u) { buffer in
                gate.lock.lock()
                defer { gate.lock.unlock() }
                guard !gate.finished else { return }
                guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 1 else {
                    gate.finished = true  // macOS emits an empty or one-frame end buffer
                    done.resume(returning: true)
                    return
                }
                frames += Int(pcm.frameLength)
                rate = pcm.format.sampleRate
                if let ch = pcm.floatChannelData?[0] {
                    for i in 0..<Int(pcm.frameLength) { peak = max(peak, abs(ch[i])) }
                } else if let ch = pcm.int16ChannelData?[0] {
                    for i in 0..<Int(pcm.frameLength) { peak = max(peak, abs(Float(ch[i]) / 32768)) }
                }
                if let path {
                    if file == nil {
                        file = try? AVAudioFile(forWriting: URL(fileURLWithPath: path), settings: pcm.format.settings,
                                                commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
                    }
                    try? file?.write(from: pcm)
                }
            }
        }
        #expect(completed, "System voice did not finish rendering within 15 seconds")
        return (frames, rate, peak)
    }

    @Test func onDeviceVoiceRendersTheReply() async throws {
        let speech = SystemSpeech()
        #expect(speech.utterance("   ") == nil)  // a blank line is never spoken
        let u = try #require(speech.utterance("  \(Self.reply)\n"))
        #expect(u.speechString == Self.reply)
        let out = ProcessInfo.processInfo.environment["FREEFALL_REPLY_WAV"]
        let r = await Self.render(u, to: out)
        #expect(r.rate > 0)
        let seconds = Double(r.frames) / r.rate
        // Three words at normal speed: well under a second is silence or a
        // stub, several seconds a stuck voice.
        #expect(seconds > 0.4 && seconds < 5, "rendered \(seconds) s")
        #expect(r.peak > 0.05, "peak \(r.peak): the audio is not silent")
    }
}
