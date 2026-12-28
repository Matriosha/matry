import AppKit
import AVFoundation
import Foundation
import FreefallClient
import FreefallCore
import SwiftUI

/// Automatic health check & 1-click setup assistant for Matry.
///
/// Checks permissions, AI brain, workspace/Downloads folder access, neural voice,
/// and developer runtimes (Node, Python, Go, Git, Homebrew). Fixes safe items
/// automatically (creates workspace folders, refreshes status, installs missing
/// CLI tools via Homebrew on click) and opens the exact macOS System Settings
/// pane for permissions Apple requires a human click to grant.
struct SetupDoctorSection: View {
    @ObservedObject var state: AppState
    @ViewState private var checks: [CheckItem] = []
    @ViewState private var statusNote: String?
    @ViewState private var busyTool: String?

    struct CheckItem: Identifiable {
        let id: String
        let title: String
        let detail: String
        let ok: Bool
        let actionTitle: String?
        let action: (() -> Void)?
    }

    var body: some View {
        Section(header: FormHeader("Automatic Setup Doctor")) {
            HStack {
                let passing = checks.filter(\.ok).count
                Text(checks.isEmpty ? "Checking setup…" : "\(passing) of \(checks.count) ready")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(passing == checks.count && !checks.isEmpty ? P.landed : P.ink)
                Spacer()
                Button("Run Auto-Fix") {
                    runAutoFix()
                }
                .buttonStyle(PrimaryButton())
                Button("Refresh") {
                    refresh()
                }
                .buttonStyle(SecondaryButton())
            }

            if let note = statusNote {
                Text(note)
                    .font(T.caption)
                    .foregroundStyle(P.ink2)
            }

            ForEach(checks) { item in
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: item.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(item.ok ? P.landed : P.hold)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(P.ink)
                        Text(item.detail)
                            .font(T.caption)
                            .foregroundStyle(P.ink2)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 6)
                    if busyTool == item.id {
                        ProgressView().controlSize(.small)
                    } else if let actionTitle = item.actionTitle, let action = item.action {
                        Button(actionTitle, action: action)
                            .buttonStyle(SecondaryButton())
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .onAppear { refresh() }
    }

    private func runAutoFix() {
        let fm = FileManager.default
        let projectsURL = fm.homeDirectoryForCurrentUser.appendingPathComponent("Desktop/MatryProjects")
        var fixed: [String] = []
        if !fm.fileExists(atPath: projectsURL.path) {
            do {
                try fm.createDirectory(at: projectsURL, withIntermediateDirectories: true)
                fixed.append("Created MatryProjects folder")
            } catch {
                statusNote = "Couldn't create Desktop/MatryProjects: \(error.localizedDescription)"
            }
        }
        if state.status != .connected {
            state.connect()
            fixed.append("Reconnected AI brain")
        }
        refresh()
        statusNote = fixed.isEmpty
            ? "All automatic items are already set up."
            : fixed.joined(separator: " · ")
    }

    private func refresh() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let projects = home.appendingPathComponent("Desktop/MatryProjects")
        let downloads = home.appendingPathComponent("Downloads")

        var items: [CheckItem] = []

        // 1. Screen Recording
        let sr = CGPreflightScreenCaptureAccess()
        items.append(CheckItem(
            id: "screen",
            title: "Screen Recording",
            detail: sr ? "Allowed — Matry can see your screen." : "Needed so Matry can see apps, PDFs, and UI references.",
            ok: sr,
            actionTitle: sr ? nil : "Open Settings",
            action: sr ? nil : { openPrivacy("Privacy_ScreenCapture") }
        ))

        // 2. Accessibility
        let ax = AXIsProcessTrusted()
        items.append(CheckItem(
            id: "ax",
            title: "Accessibility Control",
            detail: ax ? "Allowed — Matry can click & type when you ask." : "Needed for Drive and Background app actions.",
            ok: ax,
            actionTitle: ax ? nil : "Open Settings",
            action: ax ? nil : { openPrivacy("Privacy_Accessibility") }
        ))

        // 3. Microphone
        let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        let micOK = micStatus == .authorized
        items.append(CheckItem(
            id: "mic",
            title: "Microphone",
            detail: micOK ? "Allowed — ready for Live Call & voice." : "Needed to talk with Matry.",
            ok: micOK,
            actionTitle: micOK ? nil : "Allow / Settings",
            action: micOK ? nil : {
                if micStatus == .notDetermined {
                    AVCaptureDevice.requestAccess(for: .audio) { _ in
                        DispatchQueue.main.async { refresh() }
                    }
                } else {
                    openPrivacy("Privacy_Microphone")
                }
            }
        ))

        // 4. Desktop/MatryProjects Workspace
        var isDir: ObjCBool = false
        let projExists = fm.fileExists(atPath: projects.path, isDirectory: &isDir) && isDir.boolValue
        let projWritable = projExists && fm.isWritableFile(atPath: projects.path)
        items.append(CheckItem(
            id: "projects",
            title: "Projects Folder (Desktop/MatryProjects)",
            detail: projWritable ? "Ready & writable for sandbox websites/apps." : "Missing or macOS blocked Desktop access.",
            ok: projWritable,
            actionTitle: projWritable ? "Open" : "Fix / Grant",
            action: {
                if !projExists {
                    try? fm.createDirectory(at: projects, withIntermediateDirectories: true)
                }
                if !fm.isWritableFile(atPath: projects.path) {
                    openPrivacy("Privacy_FilesAndFolders")
                } else {
                    NSWorkspace.shared.open(projects)
                }
                refresh()
            }
        ))

        // 5. Downloads Folder Access
        let dlReadable = fm.isReadableFile(atPath: downloads.path)
        items.append(CheckItem(
            id: "downloads",
            title: "Downloads Folder Access",
            detail: dlReadable ? "Ready — Matry can grab & read your latest PDFs." : "macOS blocked Downloads access.",
            ok: dlReadable,
            actionTitle: dlReadable ? "Open" : "Grant Access",
            action: {
                if dlReadable {
                    NSWorkspace.shared.open(downloads)
                } else {
                    openPrivacy("Privacy_FilesAndFolders")
                }
            }
        ))

        // 6. AI Brain
        let brainOK = state.status == .connected
        items.append(CheckItem(
            id: "brain",
            title: "AI Brain Connection",
            detail: brainOK ? "Connected (\(state.provider))." : "Not connected yet.",
            ok: brainOK,
            actionTitle: brainOK ? nil : "Connect",
            action: brainOK ? nil : { state.connect() }
        ))

        // 7. Developer Runtimes
        let hasBrew = findExecutable("brew") != nil
        for (tool, label, brewPkg) in [
            ("node", "Node.js / npm (JS, React, Next.js)", "node"),
            ("go", "Go (Go backends & web servers)", "go"),
            ("python3", "Python 3 (FastAPI, Flask, scripts)", "python"),
        ] {
            let found = findExecutable(tool) != nil
            items.append(CheckItem(
                id: "rt_\(tool)",
                title: label,
                detail: found ? "Installed & ready for sandbox builds." : (hasBrew ? "Not installed — click Install to add it." : "Not installed."),
                ok: found,
                actionTitle: (!found && hasBrew) ? "Install" : nil,
                action: (!found && hasBrew) ? { installWithBrew(id: "rt_\(tool)", pkg: brewPkg) } : nil
            ))
        }

        // 8. Neural Voice
        let voiceOK = NeuralVoiceEngine.shared.isInstalled
        items.append(CheckItem(
            id: "voice",
            title: "Natural Neural Voice (Kokoro)",
            detail: voiceOK ? "Downloaded & ready on this Mac." : "Optional — download inside Voice & Call.",
            ok: voiceOK,
            actionTitle: nil,
            action: nil
        ))

        checks = items
    }

    private func findExecutable(_ name: String) -> String? {
        let dirs = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path,
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cargo/bin").path,
            "/usr/bin",
        ]
        for dir in dirs {
            let path = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    private func installWithBrew(id: String, pkg: String) {
        guard let brew = findExecutable("brew") else { return }
        busyTool = id
        statusNote = "Installing \(pkg) via Homebrew…"
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: brew)
            p.arguments = ["install", pkg]
            let ok = (try? { try p.run(); p.waitUntilExit(); return p.terminationStatus == 0 }()) ?? false
            DispatchQueue.main.async {
                busyTool = nil
                statusNote = ok ? "✓ Installed \(pkg)." : "Couldn't install \(pkg). Try again or install manually."
                refresh()
            }
        }
    }

    private func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
