import AppKit
import FreefallClient
import Security

enum GoogleService: String, CaseIterable {
    case gmail = "Gmail", calendar = "Google Calendar", meet = "Google Meet", drive = "Google Drive", docs = "Google Docs"
    var permissions: [GooglePermission] {
        switch self {
        case .gmail: return [.mailRead, .draft, .send]
        case .calendar: return [.events, .write, .calendars]
        case .meet: return [.scheduled, .instant]
        case .drive: return [.files, .upload]
        case .docs: return [.documents, .edit]
        }
    }
}

enum GooglePermission: String, Codable, CaseIterable {
    case mailRead = "Read and search mail"
    case draft = "Save drafts"
    case send = "Send reviewed mail"
    case events = "Read owned calendars"
    case write = "Manage owned events"
    case calendars = "Choose another owned calendar"
    case scheduled = "Schedule Meet via Calendar"
    case instant = "Create instant meetings"
    case files = "Open app-authorized files"
    case upload = "Upload new files"
    case documents = "Read selected Docs"
    case edit = "Create and append to Docs"

    var scope: String {
        let name: String
        switch self {
        case .mailRead: name = "gmail.readonly"
        case .draft: name = "gmail.compose"
        case .send: name = "gmail.send"
        case .events: name = "calendar.events.owned.readonly"
        case .write, .scheduled: name = "calendar.events.owned"
        case .calendars: name = "calendar.calendarlist.readonly"
        case .instant: name = "meetings.space.created"
        case .files, .upload, .documents, .edit: name = "drive.file"
        }
        return "https://www.googleapis.com/auth/" + name
    }

    func satisfied(by scopes: Set<String>) -> Bool {
        scopes.contains(scope) || (self == .events && scopes.contains(Self.write.scope))
            || (self == .send && scopes.contains(Self.draft.scope))
    }

    static func request(_ permissions: Set<Self>) -> Set<String> {
        var scopes = Set(permissions.map(\.scope))
        if scopes.contains(Self.write.scope) { scopes.remove(Self.events.scope) }
        if scopes.contains(Self.draft.scope) { scopes.remove(Self.send.scope) }
        return scopes.union(["openid", "email"])
    }
}

enum GoogleError: String, LocalizedError {
    case sensitiveFile = "This looks like a credential file. Choose a file without account keys or tokens."
    case clientSetup = "Google rejected Matry’s app credentials. Check the app setup and Keychain access."
    case signIn = "Couldn’t verify Google sign-in. Try again."
    case denied = "Google access declined."
    case timeout = "Sign-in timed out. Close the Google tab and try again."
    case account = "Different account selected. Use Switch account to change accounts."
    case expired = "Session expired. Reconnect in Settings → Connectors."
    case permission = "Permission required. Manage access in Settings → Connectors."
    case keychain = "Couldn’t access Keychain. Unlock it and try again."
    case network = "Google is unavailable. Check your connection."
    case response = "Unexpected Google response. Check the item in Google."
    case conflict = "The item changed or already exists. Refresh before continuing."
    case invalid = "Check the required fields, addresses, dates and file size."
    case unknown = "Couldn’t confirm the change. Check Google before trying again."
    case cancelled = "Cancelled"
    var errorDescription: String? { rawValue }
    static func safe(_ error: Error) -> String { (error as? Self)?.rawValue ?? Self.network.rawValue }
}

struct GoogleGrant: Codable {
    let client: String
    let subject: String
    let email: String
    var refresh: String
    var access: String
    var expires: Date
    var scopes: Set<String>
    var enabled: Set<GooglePermission>

    func allows(_ permission: GooglePermission) -> Bool {
        enabled.contains(permission) && permission.satisfied(by: scopes)
    }
}

protocol GoogleVault: AnyObject {
    var removalPending: Bool { get set }
    func load() throws -> GoogleGrant?
    func store(_ grant: GoogleGrant?) throws
}

/// A single atomic Keychain item, separate from the model API key service.
/// Never merge a new sign-in with a previous refresh token.
final class GoogleKeychain: GoogleVault {
    // Native test builds must never overwrite an existing Desktop refresh grant.
    let account: String
    let removalKey: String

    init(native: Bool = Bundle.main.object(forInfoDictionaryKey: "MatryGoogleNative") as? Bool == true) {
        account = native ? "apple-v1" : "active-v1"
        removalKey = KeychainStore.service + (native ? ".google.apple.removalPending" : ".google.removalPending")
    }

    // Only a boolean survives a failed deletion. Never restore a grant that
    // the user asked us to remove, even after restarting the app.
    var removalPending: Bool {
        get { UserDefaults.standard.bool(forKey: removalKey) }
        set { UserDefaults.standard.set(newValue, forKey: removalKey) }
    }

    static func persistedData(_ grant: GoogleGrant) throws -> Data {
        // The short-lived bearer stays in memory. Preserve the v1 format
        // so an earlier app can still refresh this account on launch.
        var saved = grant
        saved.access = ""
        saved.expires = .distantPast
        return try PropertyListEncoder().encode(saved)
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: KeychainStore.service + ".google.oauth",
         kSecAttrAccount as String: account]
    }

    var hasSession: Bool {
        var q = query
        q[kSecReturnAttributes as String] = true
        return SecItemCopyMatching(q as CFDictionary, nil) != errSecItemNotFound
    }

    func load() throws -> GoogleGrant? {
        var q = query
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let grant = try? PropertyListDecoder().decode(GoogleGrant.self, from: data) else { throw GoogleError.keychain }
        return grant
    }

    func store(_ grant: GoogleGrant?) throws {
        guard let grant else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw GoogleError.keychain }
            return
        }
        let attrs: [String: Any] = [kSecValueData as String: try Self.persistedData(grant),
                                    kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        guard KeychainWrite.save(update: { SecItemUpdate(query as CFDictionary, attrs as CFDictionary) },
                                 insert: { SecItemAdd(query.merging(attrs) { _, new in new } as CFDictionary, nil) })
        else { throw GoogleError.keychain }
    }
}

final class GoogleHTTP: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    typealias Transport = (URLRequest) async throws -> (Data, Int)
    private let mock: Transport?
    private let session: URLSession

    init(mock: Transport? = nil) {
        self.mock = mock
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 45
        session = URLSession(configuration: config)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    func cancel() { session.invalidateAndCancel() }

    func fetch(_ request: URLRequest) async throws -> [String: Any] {
        try Task.checkCancellation()
        let data: Data, status: Int
        do {
            if let mock { (data, status) = try await mock(request) }
            else {
                let (bytes, response) = try await session.data(for: request, delegate: self)
                data = bytes
                status = (response as? HTTPURLResponse)?.statusCode ?? 0
            }
        } catch { throw GoogleError.network }
        try Task.checkCancellation()
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if request.url?.path == "/token", status == 400 || status == 401 {
            let reason = json?["error"] as? String
            if reason == "invalid_client" || (reason == "invalid_request" &&
                (json?["error_description"] as? String)?.contains("client_secret") == true) {
                throw GoogleError.clientSetup
            }
        }
        if status == 401 || (status == 400 && json?["error"] as? String == "invalid_grant") { throw GoogleError.expired }
        if status == 400 && request.url?.path == "/token" { throw GoogleError.signIn }
        if status == 403 { throw GoogleError.permission }
        if status == 409 || status == 412 { throw GoogleError.conflict }
        guard (200...299).contains(status) else { throw GoogleError.network }
        if status == 204 || data.isEmpty || request.url?.path == "/revoke" { return [:] }
        guard let json else { throw GoogleError.response }
        return json
    }

    func oauth(_ path: String, _ params: [String: String]) async throws -> [String: Any] {
        guard path == "token" || path == "revoke" else { throw GoogleError.invalid }
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/" + path)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(params.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
        }.joined(separator: "&").utf8)
        return try await fetch(request)
    }
}

@MainActor
final class GoogleOAuthConnector: ObservableObject {
    static let shared: GoogleOAuthConnector = {
        let native = Bundle.main.object(forInfoDictionaryKey: "MatryGoogleNative") as? Bool == true
        if native {
            return GoogleOAuthConnector(clientSecret: { nil }, native: true, browser: { client, scopes in
                try await GoogleMacSignIn.signIn(client: client, scopes: scopes)
            })
        }
        return GoogleOAuthConnector()
    }()
    typealias Browser = (String, Set<String>) async throws -> GoogleLoopback.Grant
    @Published private(set) var statusMessage = "Not connected"
    @Published private(set) var isAuthenticating = false
    @Published private(set) var revoking = false
    @Published private(set) var removalPending = false
    private static let removalWarning = "Access blocked. Unlock Keychain and retry local removal. Check access in your Google Account."
    @Published private(set) var legacyItems = false
    @Published private(set) var awaitingBrowserClose = false
    private var browserHold: UUID?
    private let legacyAccounts = ["MATRY_GOOGLE_ACCESS_TOKEN", "MATRY_GOOGLE_REFRESH_TOKEN",
                                  "MATRY_GOOGLE_EMAIL", "MATRY_GOOGLE_CLIENT_ID"]

    func removeLegacyItems() {
        for name in legacyAccounts where KeychainStore.has(account: name) {
            guard KeychainStore.delete(account: name) else { statusMessage = GoogleError.keychain.rawValue; return }
        }
        legacyItems = false
        UserDefaults.standard.removeObject(forKey: "matry.google.tokenExpiry")
        statusMessage = "Old sign-in removed locally. Review access in Google Account."
    }

    func browserClosed() {
        if let browserHold { ConnectorPrivacy.end(browserHold) }
        browserHold = nil
        awaitingBrowserClose = false
    }
    @Published private var grant: GoogleGrant?
    private let vault: GoogleVault
    private let client: String
    private let native: Bool
    private let clientSecret: () -> String?
    private let browser: Browser
    private let mock: GoogleHTTP.Transport?
    private var http: GoogleHTTP
    private var auth: Task<Void, Never>?
    private var refresh: Task<Void, Error>?
    private(set) var generation = UUID()
    var onReset: (() -> Void)?
    var isConnected: Bool { grant != nil }
    var connectedEmail: String { grant?.email ?? "" }
    var enabled: Set<GooglePermission> { grant?.enabled ?? [] }
    var busy: Bool { isAuthenticating || revoking }
    var configured: Bool { client.range(of: #"^[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com\z"#, options: .regularExpression) != nil }
    func allows(_ permission: GooglePermission) -> Bool { grant?.allows(permission) == true && !busy }
    var granted: Set<GooglePermission> { enabled.filter { grant?.allows($0) == true } }

    init(client: String = Bundle.main.object(forInfoDictionaryKey: "MatryGoogleClientID") as? String ?? "",
         clientSecret: @escaping () -> String? = { KeychainStore.read(account: "MATRY_GOOGLE_CLIENT_SECRET") },
         native: Bool = false, vault: GoogleVault = GoogleKeychain(), mock: GoogleHTTP.Transport? = nil,
         browser: @escaping Browser = GoogleLoopback.signIn) {
        self.client = client
        self.native = native
        self.clientSecret = native ? { nil } : clientSecret
        self.vault = vault
        self.browser = browser
        self.mock = mock
        http = GoogleHTTP(mock: mock)
        if vault.removalPending {
            removalPending = true
            statusMessage = Self.removalWarning
            return
        }
        if mock == nil { legacyItems = legacyAccounts.contains(where: KeychainStore.has(account:)) }
        do {
            if let saved = try vault.load(), saved.client == client, configured {
                grant = saved
                statusMessage = enabled == granted ? "Connected" : "Limited access"
            } else if !configured { statusMessage = "Google sign-in is unavailable in this build." }
        } catch { statusMessage = GoogleError.keychain.rawValue }
    }

    private func invalidate() {
        if browserHold != nil { awaitingBrowserClose = true }
        generation = UUID()
        auth?.cancel()
        auth = nil
        isAuthenticating = false
        refresh?.cancel()
        refresh = nil
        http.cancel()
        http = GoogleHTTP(mock: mock)
        onReset?()
    }

    func cancelSignIn() {
        guard isAuthenticating else { return }
        invalidate()
        if native { browserClosed() }
        statusMessage = native ? "Cancelled" : "Cancelled. Close the Google sign-in tab."
    }

    func signIn(_ selected: Set<GooglePermission>, switching: Bool = false) {
        guard configured, !busy, !removalPending, !awaitingBrowserClose else { return }
        let expected = switching ? nil : grant?.subject
        invalidate()
        let ticket = generation
        isAuthenticating = true
        statusMessage = isConnected ? "Reconnecting…" : "Connecting…"
        if mock == nil { browserHold = ConnectorPrivacy.begin() }
        auth = Task {
            defer {
                if generation == ticket {
                    isAuthenticating = false
                    auth = nil
                    if mock == nil { NSApp.activate(ignoringOtherApps: true) }
                }
            }
            do {
                let code = try await browser(client, GooglePermission.request(selected))
                try check(ticket)
                browserClosed()
                var tokenParams: [String: String] = [
                    "code": code.code, "redirect_uri": code.redirect, "code_verifier": code.verifier,
                    "client_id": client, "grant_type": "authorization_code"
                ]
                if let secret = clientSecret()?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty {
                    tokenParams["client_secret"] = secret
                }
                let tokens = try await http.oauth("token", tokenParams)
                try check(ticket)
                guard let access = tokens["access_token"] as? String, !access.isEmpty,
                      let refresh = tokens["refresh_token"] as? String, !refresh.isEmpty,
                      let scope = tokens["scope"] as? String, let ttl = tokens["expires_in"] as? Double, ttl > 0
                else { throw GoogleError.signIn }
                var request = URLRequest(url: URL(string: "https://openidconnect.googleapis.com/v1/userinfo")!)
                request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization")
                let user = try await http.fetch(request)
                try check(ticket)
                guard let subject = user["sub"] as? String, !subject.isEmpty,
                      let email = user["email"] as? String, email.contains("@"),
                      user["email_verified"] as? Bool == true else { throw GoogleError.signIn }
                guard expected == nil || expected == subject else { throw GoogleError.account }
                let next = GoogleGrant(client: client, subject: subject, email: email, refresh: refresh,
                    access: access, expires: Date().addingTimeInterval(ttl - 60),
                    scopes: Set(scope.components(separatedBy: " ")), enabled: selected)
                try vault.store(next)
                grant = next
                statusMessage = granted == selected ? "Connected" : "Limited access"
            } catch {
                if generation == ticket {
                    if native || error as? GoogleError == .denied { browserClosed() }
                    awaitingBrowserClose = browserHold != nil
                    statusMessage = GoogleError.safe(error)
                }
            }
        }
    }

    func disable(_ service: GoogleService) {
        guard var saved = grant, !busy else { return }
        invalidate()
        saved.enabled.subtract(service.permissions)
        do {
            try vault.store(saved)
            grant = saved
            statusMessage = "Disabled locally. Google access remains until revoked."
        } catch { statusMessage = GoogleError.keychain.rawValue }
    }

    func disconnect(revoke: Bool) async {
        guard !revoking else { return }
        invalidate()
        let old = grant
        grant = nil
        revoking = true
        defer { revoking = false }
        // Remove local credentials before waiting on network I/O.
        vault.removalPending = true
        removalPending = true
        do {
            try vault.store(nil)
            vault.removalPending = false
            removalPending = false
        } catch {
            statusMessage = Self.removalWarning
        }
        var result = "Disconnected locally. Google access may still be active."
        if revoke, let old {
            do {
                _ = try await http.oauth("revoke", ["token": old.refresh])
                result = "Disconnected and revoked"
            } catch { result = "Revocation unconfirmed. Remove Matry in your Google Account." }
        }
        statusMessage = removalPending ? Self.removalWarning : result
    }

    func check(_ ticket: UUID) throws {
        guard generation == ticket, !Task.isCancelled else { throw GoogleError.cancelled }
    }

    private func refreshOnce(_ saved: GoogleGrant, ticket: UUID) async throws {
        if let refresh { return try await refresh.value }
        let task = Task<Void, Error> {
            try check(ticket)
            var refreshParams: [String: String] = [
                "refresh_token": saved.refresh, "client_id": client, "grant_type": "refresh_token"
            ]
            if let secret = clientSecret()?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty {
                refreshParams["client_secret"] = secret
            }
            let tokens = try await http.oauth("token", refreshParams)
            try check(ticket)
            guard let access = tokens["access_token"] as? String, !access.isEmpty,
                  let ttl = tokens["expires_in"] as? Double, ttl > 0 else { throw GoogleError.expired }
            var next = saved
            next.access = access
            next.expires = Date().addingTimeInterval(ttl - 60)
            if let rotated = tokens["refresh_token"] as? String, !rotated.isEmpty { next.refresh = rotated }
            if let scope = tokens["scope"] as? String { next.scopes = Set(scope.components(separatedBy: " ")) }
            try vault.store(next)
            grant = next
            if granted != enabled { statusMessage = "Limited access" }
        }
        refresh = task
        defer { if generation == ticket { refresh = nil } }
        try await task.value
    }

    /// Validate the target and operation before requesting or attaching any bearer.
    private static func accepts(_ request: URLRequest, permissions: Set<GooglePermission>) -> Bool {
        guard let url = request.url, url.scheme == "https", url.port == nil,
              url.user == nil, url.password == nil, url.fragment == nil,
              request.value(forHTTPHeaderField: "Host") == nil,
              request.value(forHTTPHeaderField: "X-HTTP-Method-Override") == nil else { return false }
        let path = url.path
        guard !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return false }
        switch (url.host, request.httpMethod) {
        case ("gmail.googleapis.com", "GET"):
            return permissions == [.mailRead] && (path == "/gmail/v1/users/me/messages"
                || path.hasPrefix("/gmail/v1/users/me/messages/") || path.hasPrefix("/gmail/v1/users/me/threads/"))
        case ("gmail.googleapis.com", "POST"):
            return (permissions == [.draft] && path == "/gmail/v1/users/me/drafts")
                || (permissions == [.send] && path == "/gmail/v1/users/me/messages/send")
        case ("docs.googleapis.com", "GET"):
            return permissions == [.documents] && path.hasPrefix("/v1/documents/")
        case ("docs.googleapis.com", "POST"):
            return permissions == [.edit] && (path == "/v1/documents"
                || (path.hasPrefix("/v1/documents/") && path.hasSuffix(":batchUpdate")))
        case ("meet.googleapis.com", "POST"):
            return permissions == [.instant] && path == "/v2/spaces"
        case ("www.googleapis.com", _):
            if path == "/drive/v3/files" {
                return request.httpMethod == "GET" && (permissions == [.files] || permissions == [.documents])
            }
            if path == "/upload/drive/v3/files" {
                return request.httpMethod == "POST" && permissions == [.upload]
            }
            if path == "/calendar/v3/users/me/calendarList" {
                return request.httpMethod == "GET" && permissions == [.calendars]
            }
            let parts = path.split(separator: "/")
            guard parts.count == 5 || parts.count == 6, path.hasPrefix("/calendar/v3/calendars/"),
                  parts[4] == "events", parts[3] == "primary" || permissions.contains(.calendars) else { return false }
            let operation = permissions.subtracting([.calendars])
            switch request.httpMethod {
            case "GET": return operation == [.events] || (operation == [.scheduled] && parts.count == 6)
            case "POST": return parts.count == 5 && (operation == [.write] || operation == [.scheduled])
            case "PATCH", "DELETE": return parts.count == 6 && (operation == [.write] || operation == [.scheduled])
            default: return false
            }
        default: return false
        }
    }

    func perform(_ request: URLRequest, requiring permissions: Set<GooglePermission>, ticket: UUID) async throws -> [String: Any] {
        try check(ticket)
        guard let saved = grant, !busy, !permissions.isEmpty, permissions.isSubset(of: granted),
              Self.accepts(request, permissions: permissions)
        else { throw GoogleError.permission }
        do {
            if saved.access.isEmpty || saved.expires <= Date() { try await refreshOnce(saved, ticket: ticket) }
            try check(ticket)
            guard let current = grant, current.subject == saved.subject, permissions.isSubset(of: granted)
            else { throw GoogleError.permission }
            var authenticated = request
            authenticated.setValue("Bearer " + current.access, forHTTPHeaderField: "Authorization")
            let json = try await http.fetch(authenticated)
            try check(ticket)
            return json
        } catch GoogleError.expired {
            try check(ticket)
            await disconnect(revoke: false)
            if grant == nil && !removalPending { statusMessage = GoogleError.expired.rawValue }
            throw GoogleError.expired
        } catch {
            try check(ticket)
            throw error
        }
    }
}
