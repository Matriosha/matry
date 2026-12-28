import AppKit
import CryptoKit
import Darwin
import Security

extension Data {
    var googleBase64: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

enum GoogleLoopback {
    struct Grant {
        let code: String
        let verifier: String
        let redirect: String
    }

    static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, 32, &bytes) == errSecSuccess else { throw GoogleError.signIn }
        return Data(bytes).googleBase64
    }

    static func authorizationURL(client: String, scopes: Set<String>, verifier: String, state: String, redirect: String) -> URL {
        var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        url.queryItems = [
            "client_id": client, "response_type": "code", "redirect_uri": redirect,
            "prompt": "select_account consent", "access_type": "offline",
            "scope": scopes.sorted().joined(separator: " "), "state": state,
            "code_challenge_method": "S256", "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).googleBase64
        ].map(URLQueryItem.init)
        return url.url!
    }

    enum Callback: Equatable { case denied, code(String) }

    static func parse(_ raw: String, port: UInt16, state: String) -> Callback? {
        guard raw.hasSuffix("\r\n\r\n"), !raw.contains("\0") else { return nil }
        let lines = raw.components(separatedBy: "\r\n").dropLast(2)
        let parts = lines[0].components(separatedBy: " ")
        guard parts.count == 3, parts[0] == "GET", parts[2] == "HTTP/1.1",
              parts[1].hasPrefix("/callback?"), !parts[1].contains("#"),
              let url = URLComponents(string: parts[1], encodingInvalidCharacters: false),
              let items = url.queryItems, Set(items.map(\.name)).count == items.count else { return nil }
        var hosts = [String]()
        for line in lines.dropFirst() {
            let pair = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2, !pair[0].isEmpty, !pair[0].contains(where: \.isWhitespace) else { return nil }
            let key = pair[0].lowercased()
            if key == "host" { hosts.append(pair[1].trimmingCharacters(in: .whitespaces)) }
            if key == "transfer-encoding" || key == "content-length" { return nil }
        }
        func value(_ key: String) -> String? { items.first { $0.name == key }?.value }
        guard hosts == ["127.0.0.1:\(port)"], value("state") == state, !state.isEmpty,
              value("iss").map({ $0 == "https://accounts.google.com" }) ?? true else { return nil }
        if items.contains(where: { $0.name == "error" }) {
            return value("error")?.isEmpty == false && !items.contains(where: { $0.name == "code" }) ? .denied : nil
        }
        guard let code = value("code"), !code.isEmpty, code.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        return .code(code)
    }

    static func signIn(client: String, scopes: Set<String>) async throws -> Grant {
        try await receive(client: client, scopes: scopes) { url in
            NSWorkspace.shared.open(url)
        }
    }

    static func receive(client: String, scopes: Set<String>, timeout: Duration = .seconds(180),
                        launch: @MainActor @escaping (URL) -> Bool) async throws -> Grant {
        let verifier = try random(), state = try random()
        guard let (fd, port) = bindLoopbackPort() else { throw GoogleError.signIn }
        defer { Darwin.close(fd) }
        let redirect = "http://127.0.0.1:\(port)/callback"
        let url = authorizationURL(client: client, scopes: scopes, verifier: verifier, state: state, redirect: redirect)
        try await MainActor.run {
            try Task.checkCancellation()
            guard launch(url) else { throw GoogleError.signIn }
        }
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while .now < deadline {
            try Task.checkCancellation()
            let peer = Darwin.accept(fd, nil, nil)
            guard peer >= 0 else { try await Task.sleep(for: .milliseconds(80)); continue }
            defer { Darwin.close(peer) }
            guard fcntl(peer, F_SETFL, O_NONBLOCK) == 0 else { continue }
            var yes: Int32 = 1
            setsockopt(peer, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4)
            let limit = min(deadline, ContinuousClock.now.advanced(by: .seconds(2)))
            var data = Data(), buf = [UInt8](repeating: 0, count: 4096)
            while .now < limit && data.count < 16384 {
                try Task.checkCancellation()
                let n = Darwin.read(peer, &buf, buf.count)
                if n == 0 { break }
                if n < 0 {
                    guard errno == EAGAIN else { break }
                    try await Task.sleep(for: .milliseconds(20))
                    continue
                }
                data.append(contentsOf: buf.prefix(n))
                if data.range(of: Data("\r\n\r\n".utf8)) != nil { break }
            }
            try Task.checkCancellation()
            guard .now < limit, data.count <= 16384, let raw = String(data: data, encoding: .utf8),
                  let result = parse(raw, port: port, state: state) else { continue }
            // Only the first validated response consumes this listener. Never echo the URL or code.
            let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'none'; script-src 'unsafe-inline'\r\nConnection: close\r\n\r\n<script>history.replaceState(null,'','/')</script>Return to Matry to check sign-in. You may close this tab."
            _ = response.withCString { Darwin.write(peer, $0, strlen($0)) }
            guard case .code(let code) = result else { throw GoogleError.denied }
            return Grant(code: code, verifier: verifier, redirect: redirect)
        }
        throw GoogleError.timeout
    }

    private static func bindLoopbackPort() -> (Int32, UInt16)? {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { Darwin.close(fd); return nil }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0, Darwin.listen(fd, 1) == 0 else {
            Darwin.close(fd)
            return nil
        }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &len)
            }
        }
        guard nameRes == 0 else {
            Darwin.close(fd)
            return nil
        }
        return (fd, UInt16(bigEndian: addr.sin_port))
    }
}
