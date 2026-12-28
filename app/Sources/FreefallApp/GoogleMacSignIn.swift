import AppKit
import AuthenticationServices

/// Google Apple-platform clients use a reversed client ID, PKCE and no client secret.
@MainActor
final class GoogleMacSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let window: NSWindow
    private var session: ASWebAuthenticationSession?
    private var continuation: CheckedContinuation<GoogleLoopback.Grant, Error>?
    private var timeout: Task<Void, Never>?

    private init(window: NSWindow) { self.window = window }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { window }

    nonisolated static func scheme(_ client: String) -> String {
        client.split(separator: ".").reversed().joined(separator: ".")
    }

    nonisolated static func code(_ url: URL, client: String, state: String) throws -> String {
        let redirect = scheme(client) + ":/oauth2redirect"
        guard !state.isEmpty, url.absoluteString.hasPrefix(redirect + "?"), url.fragment == nil,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              Set(items.map(\.name)).count == items.count else { throw GoogleError.signIn }
        func value(_ key: String) -> String? { items.first { $0.name == key }?.value }
        guard value("state") == state, value("iss").map({ $0 == "https://accounts.google.com" }) ?? true
        else { throw GoogleError.signIn }
        if items.contains(where: { $0.name == "error" }) { throw GoogleError.denied }
        guard let code = value("code"), !code.isEmpty, code.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw GoogleError.signIn }
        return code
    }

    static func signIn(client: String, scopes: Set<String>) async throws -> GoogleLoopback.Grant {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { throw GoogleError.signIn }
        let flow = GoogleMacSignIn(window: window)
        return try await flow.start(client, scopes)
    }

    private func start(_ client: String, _ scopes: Set<String>) async throws -> GoogleLoopback.Grant {
        let verifier = try GoogleLoopback.random()
        let state = try GoogleLoopback.random()
        let scheme = Self.scheme(client)
        let redirect = scheme + ":/oauth2redirect"
        let url = GoogleLoopback.authorizationURL(client: client, scopes: scopes, verifier: verifier,
                                                  state: state, redirect: redirect)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                let auth = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { [weak self] url, _ in
                    Task { @MainActor in
                        guard let self else { return }
                        self.finish(Result {
                            guard let url else { throw GoogleError.cancelled }
                            let code = try Self.code(url, client: client, state: state)
                            return GoogleLoopback.Grant(code: code, verifier: verifier, redirect: redirect)
                        })
                    }
                }
                auth.presentationContextProvider = self
                session = auth
                guard auth.start() else { finish(.failure(GoogleError.signIn)); return }
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(180)) } catch { return }
                    self?.finish(.failure(GoogleError.timeout))
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(GoogleError.cancelled)) }
        }
    }

    private func finish(_ result: Result<GoogleLoopback.Grant, Error>) {
        guard let pending = continuation else { return }
        continuation = nil
        timeout?.cancel()
        timeout = nil
        session?.cancel()
        session = nil
        pending.resume(with: result)
    }
}
