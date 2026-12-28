import AppKit
import Foundation
import FreefallClient
import FreefallCore
import SwiftUI

/// Clean 3-option Quick Setup hub at the top of Settings → Models:
///   • ChatGPT Plan (direct login, no API key)
///   • Gemini (free tier API key from Google AI Studio)
///   • Claude (API key — with honest Anthropic subscription note)
struct ProviderQuickSetup: View {
    @ObservedObject var state: AppState
    @ViewState private var geminiKey = ""
    @ViewState private var claudeKey = ""
    @ViewState private var showGeminiPaste = false
    @ViewState private var showClaudePaste = false
    @ViewState private var statusNote: String?

    var body: some View {
        Section(header: FormHeader("Quick Setup")) {
            // 1. ChatGPT Plan (Codex CLI)
            HStack(spacing: 10) {
                Image(systemName: "bolt.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(P.canopy)
                VStack(alignment: .leading, spacing: 2) {
                    Text("ChatGPT Plan")
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(P.ink)
                    Text("Uses your ChatGPT subscription · no API key")
                        .font(T.caption)
                        .foregroundStyle(P.ink2)
                }
                Spacer()
                if state.useChatGPTPlan && state.chatgptSignIn.usable {
                    Label("Active", systemImage: "checkmark.circle.fill")
                        .font(.system(.caption, weight: .semibold))
                        .foregroundStyle(P.landed)
                } else if state.chatgptSignIn.usable {
                    Button("Use") { state.setUseChatGPTPlan(true) }
                        .buttonStyle(SecondaryButton())
                } else {
                    Button(state.chatgptSignIn == .missing ? "Set up" : "Sign in") {
                        state.signInToChatGPT()
                    }
                    .buttonStyle(PrimaryButton())
                }
            }
            .padding(.vertical, 2)

            // 2. Gemini (Free API Key from Google AI Studio)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 17))
                        .foregroundStyle(Color(red: 0.22, green: 0.62, blue: 1.0))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text("Gemini")
                                .font(.system(.subheadline, weight: .semibold))
                                .foregroundStyle(P.ink)
                            Text("Free tier")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(P.landed)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(P.landed.opacity(0.14)))
                        }
                        Text("Best alternative to Skydive · supports Live & Computer Use")
                            .font(T.caption)
                            .foregroundStyle(P.ink2)
                    }
                    Spacer()
                    if KeychainStore.has(account: "GEMINI_API_KEY") && state.provider == "Gemini" {
                        Label("Active", systemImage: "checkmark.circle.fill")
                            .font(.system(.caption, weight: .semibold))
                            .foregroundStyle(P.landed)
                    } else if KeychainStore.has(account: "GEMINI_API_KEY") {
                        Button("Use") {
                            state.provider = "Gemini"
                            state.model = ModelChoice.preselectedModel(provider: "Gemini")
                            state.brainSettingsChanged()
                        }
                        .buttonStyle(SecondaryButton())
                    } else {
                        Button("Get Free Key") {
                            if let url = URL(string: "https://aistudio.google.com/apikey") {
                                NSWorkspace.shared.open(url)
                            }
                            showGeminiPaste = true
                        }
                        .buttonStyle(PrimaryButton())
                    }
                }
                if showGeminiPaste || (!KeychainStore.has(account: "GEMINI_API_KEY") && state.provider == "Gemini") {
                    HStack(spacing: 8) {
                        SecureField("Paste GEMINI_API_KEY here", text: $geminiKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption))
                        Button("Save & Use") {
                            let clean = geminiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !clean.isEmpty else { return }
                            if KeychainStore.save(clean, account: "GEMINI_API_KEY") {
                                geminiKey = ""
                                showGeminiPaste = false
                                state.provider = "Gemini"
                                state.model = ModelChoice.preselectedModel(provider: "Gemini")
                                state.keySaved(account: "GEMINI_API_KEY")
                                statusNote = "Gemini key saved and connected!"
                            }
                        }
                        .buttonStyle(PrimaryButton())
                        .disabled(geminiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .padding(.vertical, 2)

            // 3. Claude (API Key — honest note about Anthropic's subscription policy)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Image(systemName: "brain.head.profile")
                        .font(.system(size: 16))
                        .foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.34))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Claude")
                            .font(.system(.subheadline, weight: .semibold))
                            .foregroundStyle(P.ink)
                        Text("Anthropic requires an API key (consumer plans can't be routed externally)")
                            .font(T.caption)
                            .foregroundStyle(P.ink2)
                    }
                    Spacer()
                    if KeychainStore.has(account: "ANTHROPIC_API_KEY") && state.provider == "Anthropic" {
                        Label("Active", systemImage: "checkmark.circle.fill")
                            .font(.system(.caption, weight: .semibold))
                            .foregroundStyle(P.landed)
                    } else if KeychainStore.has(account: "ANTHROPIC_API_KEY") {
                        Button("Use") {
                            state.provider = "Anthropic"
                            state.model = ModelChoice.preselectedModel(provider: "Anthropic")
                            state.brainSettingsChanged()
                        }
                        .buttonStyle(SecondaryButton())
                    } else {
                        Button("Add Key") {
                            if let url = URL(string: "https://console.anthropic.com/settings/keys") {
                                NSWorkspace.shared.open(url)
                            }
                            showClaudePaste = true
                        }
                        .buttonStyle(SecondaryButton())
                    }
                }
                if showClaudePaste || (!KeychainStore.has(account: "ANTHROPIC_API_KEY") && state.provider == "Anthropic") {
                    HStack(spacing: 8) {
                        SecureField("Paste ANTHROPIC_API_KEY here", text: $claudeKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption))
                        Button("Save & Use") {
                            let clean = claudeKey.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !clean.isEmpty else { return }
                            if KeychainStore.save(clean, account: "ANTHROPIC_API_KEY") {
                                claudeKey = ""
                                showClaudePaste = false
                                state.provider = "Anthropic"
                                state.model = ModelChoice.preselectedModel(provider: "Anthropic")
                                state.keySaved(account: "ANTHROPIC_API_KEY")
                                statusNote = "Claude key saved and connected!"
                            }
                        }
                        .buttonStyle(PrimaryButton())
                        .disabled(claudeKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .padding(.vertical, 2)

            if let statusNote {
                Text(statusNote)
                    .font(T.caption)
                    .foregroundStyle(P.landed)
            }
        }
    }
}
