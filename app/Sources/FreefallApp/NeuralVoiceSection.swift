import FreefallClient
import FreefallCore
import SwiftUI

/// Settings > Voice section for the open-source local Kokoro-82M neural voice.
struct MatryNeuralVoiceSection: View {
    @ObservedObject var state: AppState
    @ObservedObject var neural = NeuralVoiceEngine.shared

    var body: some View {
        Section(header: FormHeader("Voice Assistant (Melodic · Open Source)")) {
            Toggle(isOn: $state.neuralVoiceEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Use Kokoro neural voice")
                        if neural.isInstalled {
                            Text("Ready")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color(red: 0.14, green: 0.65, blue: 0.36))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color(red: 0.16, green: 0.72, blue: 0.44).opacity(0.14)))
                        }
                    }
                    Text("Warm, human-like open-source voice (Apache 2.0) running 100% locally on your Mac. Zero API keys needed.")
                        .font(Theme.Typography.callout)
                        .foregroundStyle(Theme.Palette.ink2)
                }
            }

            if neural.isInstalled {
                Picker("Assistant voice", selection: $state.neuralVoiceName) {
                    ForEach(KokoroVoiceOption.all) { v in
                        Text("\(v.name) — \(v.description)").tag(v.id)
                    }
                }
                .disabled(!state.neuralVoiceEnabled)

                LabeledContent("Preview") {
                    Button("Test voice") {
                        state.playTestReply("Hi, I'm Matry. Just tell me what you need, and I'll handle it quietly or right in front of you.")
                    }
                }
                .disabled(!state.neuralVoiceEnabled)
            } else {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(neural.isDownloading ? neural.downloadStatus : "Voice model not downloaded yet")
                            .font(Theme.Typography.callout)
                            .foregroundStyle(Theme.Palette.ink2)
                        if let err = neural.downloadError {
                            Text(err)
                                .font(Theme.Typography.caption)
                                .foregroundStyle(.red)
                        }
                    }
                    Spacer()
                    if neural.isDownloading {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Download (~120 MB)") { neural.downloadModel() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .onAppear { neural.refreshInstalled() }
    }
}
