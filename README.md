# Matry for macOS

[Official Website](https://matryosha.in/) · [Download source ZIP](https://github.com/Matriosha/matry/archive/refs/heads/main.zip) · [Build instructions](#install-from-source) · [Privacy](https://matryosha.in/privacy/)

This repository is a read-only snapshot. You can build Matry on your own Mac and change your copy under the [MIT license](LICENSE). The ZIP contains source code. There is no signed Mac installer in this release.


<p align="center">
  <b>Native macOS Personal AI, Live Voice Companion &amp; Developer Tools</b>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-0.3.0-2563EB" alt="Version 0.3.0">
  <img src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple_Silicon-M1%E2%80%93M4-111827?logo=apple" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/UI-SwiftUI_%2B_Liquid_Glass-0EA5E9" alt="SwiftUI + Liquid Glass">
  <img src="https://img.shields.io/badge/license-MIT-blue" alt="License: MIT">
</p>

<p align="center">
  Talk naturally, control your Mac quietly or visibly, read PDFs with built-in OCR, and build apps in a project folder—using your <b>ChatGPT plan</b>, <b>free local models</b>, or <b>your own API keys</b>.
</p>

---

## Features

- **Live Voice Call (with or without an API key)** — Start a natural hands-free call using your signed-in **ChatGPT plan** or **free local Ollama models**, or auto-upgrade to full-duplex **Gemini Live** / **OpenAI Realtime** when a key is saved. Includes barge-in interruption, adaptive smart-pause detection, mute, draggable Call Pill, and instant voice switching between `Background` and `Drive`.
- **Natural Offline Neural Voice (Kokoro-82M)** — 9 curated local neural voices (`Heart`, `Bella`, `Sky`, `Nicole`, `Emma`, `Isabella`, `Adam`, `Michael`, `George`) running locally on Apple Silicon with disk WAV caching, plus Apple Siri/macOS natural voice fallback.
- **Smart 12-Lane Intent Router** — Defaults to natural conversation so chatting or sharing feelings never hijacks your cursor. Instantly handles direct Q&A (no cluttered browser tabs), silent screen reads, `0 ms` local answers (time, date, greetings, quick math), Mac actions, PDF questions, and coding workflows.
- **Developer tools** — Matry detects installed runtimes and can create or edit projects when you grant permission. It can run build scripts with your account’s access. Use only with trusted projects.
  - **Ask-first IDE Handoff:** Detects **Antigravity**, **Cursor**, **VS Code**, and **Xcode** and asks whether to open the project there or build directly in Matry.
  - **Surgical edits & zero-break stitching:** Uses `SEARCH/REPLACE` patch blocks so fixes touch only the lines that need changing.
  - **Mandatory Verify + Security + Anti-Slop Gate:** Runs real compile/syntax checks (`vite build`, `npm run build`, `go build ./...`, `python3 -m py_compile`, `node --check`, local HTML asset checks) and a static OWASP/Semgrep-inspired security scanner before opening Safari preview.
  - **Instant Git Snapshots:** Auto-commits every verified build so saying **`"undo"`** rolls back cleanly.
  - **Pinterest UI Reference Flow:** Say *"open Pinterest and find a dashboard reference UI"*, pick a design in Safari, then say *"use this design"* to build from the screen reference.
- **Native PDF & File Brain** — Built-in macOS `PDFKit` (zero heavy Python installs) with automatic **Vision OCR** fallback for scanned PDFs, plus `.txt`, `.md`, `.csv`, `.json`, `.yaml`, `.xml`, and source code files. Attach via the **paperclip button** or **drag-and-drop** straight onto the popover to summarize documents or build apps straight from a spec.
- **Four Mac Control Modes**
  - **Background:** Works quietly inside target apps while you keep your mouse and keyboard.
  - **Drive:** Real visible mouse & keyboard control with instant takeover on mouse move or `Esc`.
  - **Preview (Dry-run):** Plans actions visually without clicking anything.
  - **Guide:** Draws boxes, arrows, and numbered steps on screen without acting.
- **Personal Memory v2 & Empathy** — Local, secret-scrubbed JSON memory for your profile, friends/aliases (fuzzy matching like `Jaime` → `Jamie`) with preferred apps, auto-learned facts, time-of-day greetings, and warm mood awareness.
- **Auto-Workspace Permission & Setup Doctor** — One-click standing permission toggle + trusted folder picker (default: `~/Desktop/MatryProjects`) and an automatic **Setup Doctor** inside **Settings → Assistant** that checks permissions, folders, AI Brain, runtimes (1-click Homebrew `Install`), and neural voice.

---

## Bring Your Own Model (or None)

| Provider | API Key Needed? | Notes |
|---|---|---|
| **ChatGPT Plan (Codex CLI)** | No | Sign in once; plans and builds with your existing subscription |
| **Local Models (Ollama)** | No | Free & offline — search and download models in one click from Settings |
| **Google Gemini / Gemini Live** | Yes | Fast planning, multimodal vision, and full-duplex live voice |
| **OpenAI / Realtime** | Yes | Standard API and low-latency duplex voice |
| **Anthropic, DeepSeek, OpenRouter, Vercel** | Yes | Compatible with any OpenAI-compatible endpoint |

**Speech-to-Text options:** Parakeet v3, Canary 180M Flash, Whisper Small, Whisper Turbo, and Apple on-device dictation.

---

## Quick Start (Build from Source)

### Requirements
- **macOS 14 or later** on Apple Silicon (`M1`–`M4`)
- Xcode Command Line Tools (`xcode-select --install`)
- Python 3.11+ or [uv](https://docs.astral.sh/uv/)
- *(Optional)* Node.js, Go, Rust, or Homebrew for project builds

### Install from source

This is a source distribution for local customization. In GitHub, choose **Code → Download ZIP**, extract it and open Terminal in the extracted directory. You can edit your copy without write access to this repository. There is no need to send us your changes.

Use macOS 14 or later on Apple silicon with Swift 6 and Python 3.12 or 3.13. Review the build scripts first. The build installs dependencies in a local virtual environment and may create a local signing identity.

**Security notice** — Matry has no public installer yet. Treat local DMGs as private test builds. Never disable Gatekeeper or paste a developer credential into Matry. Only use source you trust.

Developers can run the following from a trusted checkout. See [Google setup](GOOGLE_WORKSPACE.md) if you want to enable the optional connectors.

```bash
make app && open app/build/Matry.app
```

The resulting app is in `app/build/Matry.app`. Start with the demo in dry-run mode. Grant only the Mac permissions your selected features need.

### Customize your copy

- Edit the SwiftUI interface in `app/Sources/FreefallApp` or the Python assistant in `src/freefall`. Run `make app` again after Swift changes.
- Choose your own model in Settings. The source contains no publisher credentials. Google sign-in is optional and requires your own OAuth registration for source builds. See [Google setup](GOOGLE_WORKSPACE.md).
- Never add OAuth downloads, API keys, personal notes or recordings to your working tree. If you use Git, run `make tools-gitleaks` and `git config --local core.hooksPath .githooks` to enable the local checks.
- Keep Auto-Workspace off for untrusted projects. Review generated code before running it.

---

## Architecture Overview

```text
Matry.app (SwiftUI + AppKit, Liquid Glass UI)
  ├── LiveCallController / LiveCallPill     # Keyless & full-duplex voice calls
  ├── NeuralVoiceEngine                     # Offline Kokoro-82M ONNX TTS + caching
  ├── VoiceIntentRouter                     # 12-lane conversational & coding router
  ├── AttachmentReader                      # Native PDFKit + Vision OCR reader
  ├── MemoryLearner / MoodEngine            # Local profile, aliases & empathy
  ├── SetupDoctor                           # Health checks & 1-click setup fixes
  └── PopoverView / SettingsView            # Menu-bar UI, terminal card, mode picker
            │
            ▼  ws://127.0.0.1:8765/v1/session  (local WebSocket only)
Local Python Engine
  ├── server/session.py                     # Session loop, voice.ask & build orchestration
  ├── builder.py                            # Project workspace, PATCH, IDE & server manager
  ├── builder_skills.py                     # Design rules, OWASP scanner, verifier & Git snapshots
  ├── audio/kokoro_tts.py                   # Persistent neural voice worker
  ├── providers/                            # ChatGPT, Gemini, OpenAI, Anthropic, Ollama, etc.
  └── safety/gate.py                        # Human-in-the-loop confirmation & safety rules
```

---

## Privacy & Security

- The app normally connects to its local service on loopback. Cloud models can receive requests and context when selected.
- Google refresh credentials and the Super Mind vault key use macOS Keychain. The new vault uses authenticated encryption. Other files, including history and legacy notes, can contain plaintext.
- Auto-Workspace starts off. Command and path checks reduce mistakes. Generated programs and build tools can still access other files and the network with your account’s permissions.
- **OWASP/Semgrep-inspired checks:** Generated code is scanned for hardcoded secrets, `eval()`, `new Function()`, `shell=True`, `os.system()`, XSS patterns (`innerHTML`, `dangerouslySetInnerHTML`, `document.write`), and SQL string interpolation before previewing.
- **Prompt-injection boundary:** Attached PDFs and external files are treated strictly as untrusted data.
- Review approval prompts before sending, paying, deleting or closing tabs. Keep the stop control accessible during automated tasks.

---

## Voice & Text Examples

- **Live Call & Q&A:** *"Where is Tokyo located?"*, *"Who is this on my screen?"*, *"What time is it?"*
- **Mac Control:** *"Open WhatsApp"*, *"Summarize this email"*, *"Switch to drive mode"*, *"Back to background mode"*
- **Folders & PDFs:** *"Open my Downloads folder"*, *"Summarize the latest PDF from Downloads"*, *"Build a website based on this PDF"*
- **Developer Sandbox:** *"Build a portfolio website in React"*, *"Create a Go REST API"*, *"Open Pinterest and find a dashboard reference UI"*, *"Use this design"*, *"Fix the error in the preview"*, *"What are you doing right now?"*, *"Undo"*, *"Open the preview"*, *"Stop the website"*

---

## Shortcuts

- **Hold `⌃Space`** (customizable in **Settings → Shortcuts**) — Talk to Matry from any app
- **`Esc`** — Stop active control or dismiss overlays immediately

---

## License

Released under the [MIT License](LICENSE).

Official website: [matryosha.in](https://matryosha.in/) · [Privacy Policy](https://matryosha.in/privacy/) · [Terms of Service](https://matryosha.in/terms/)
