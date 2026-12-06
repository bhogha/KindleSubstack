import AppKit
import CryptoKit
import Foundation
import Network
import os

public struct OAuthTokens: Codable, Sendable {
    public let accessToken: String
    public let refreshToken: String?
    public let expiresAt: Date
    public let email: String?

    public init(accessToken: String, refreshToken: String?, expiresAt: Date, email: String?) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.email = email
    }

    public var isExpiredOrExpiringSoon: Bool {
        Date().addingTimeInterval(60) >= expiresAt
    }
}

public enum GoogleOAuthError: Error, LocalizedError {
    case missingClientID
    case notAuthenticated
    case missingRefreshToken
    case listenerFailed(String)
    case callbackTimeout
    case authorizationDenied(String)
    case tokenExchangeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingClientID:
            return "Google OAuth Client ID is not configured in Settings."
        case .notAuthenticated:
            return "Gmail is not connected. Please authenticate in Settings."
        case .missingRefreshToken:
            return "OAuth refresh token is missing. Please reconnect Gmail."
        case .listenerFailed(let msg):
            return "Failed to start local OAuth callback server: \(msg)"
        case .callbackTimeout:
            return "Timed out waiting for Google OAuth callback."
        case .authorizationDenied(let msg):
            return "Google authorization failed: \(msg)"
        case .tokenExchangeFailed(let msg):
            return "Token exchange failed: \(msg)"
        }
    }
}

public actor GoogleOAuthClient {
    private let keychain: KeychainStore
    private let session: URLSession

    public static let scopes = [
        "https://www.googleapis.com/auth/gmail.readonly",
        "https://www.googleapis.com/auth/gmail.send",
        "https://www.googleapis.com/auth/userinfo.email"
    ]

    public init(keychain: KeychainStore = KeychainStore(), session: URLSession = .shared) {
        self.keychain = keychain
        self.session = session
    }

    public func currentTokens() -> OAuthTokens? {
        try? keychain.getCodable(OAuthTokens.self, for: .googleOAuthTokens)
    }

    public func isConnected() -> Bool {
        currentTokens() != nil
    }

    public func disconnect() throws {
        try keychain.delete(key: .googleOAuthTokens)
    }

    public func validAccessToken(clientID: String, clientSecret: String?) async throws -> String {
        guard let tokens = currentTokens() else {
            throw GoogleOAuthError.notAuthenticated
        }
        if !tokens.isExpiredOrExpiringSoon {
            return tokens.accessToken
        }
        guard let refreshToken = tokens.refreshToken, !refreshToken.isEmpty else {
            throw GoogleOAuthError.missingRefreshToken
        }
        let refreshed = try await refreshAccessToken(
            refreshToken: refreshToken,
            clientID: clientID,
            clientSecret: clientSecret,
            existingEmail: tokens.email
        )
        try keychain.setCodable(refreshed, for: .googleOAuthTokens)
        return refreshed.accessToken
    }

    public func authenticate(clientID: String, clientSecret: String?, loginHint: String? = nil) async throws -> OAuthTokens {
        let trimmedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedClientID.isEmpty else {
            throw GoogleOAuthError.missingClientID
        }

        let codeVerifier = Self.generateCodeVerifier()
        let codeChallenge = Self.codeChallenge(for: codeVerifier)
        let state = UUID().uuidString

        let server = LoopbackOAuthServer(expectedState: state)
        let port = try await server.start()
        let redirectURI = "http://127.0.0.1:\(port)/callback"

        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        var queryItems = [
            URLQueryItem(name: "client_id", value: trimmedClientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: Self.scopes.joined(separator: " ")),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state)
        ]
        if let loginHint, !loginHint.isEmpty {
            queryItems.append(URLQueryItem(name: "login_hint", value: loginHint))
        }
        components.queryItems = queryItems

        guard let authURL = components.url else {
            await server.stop()
            throw GoogleOAuthError.listenerFailed("Invalid OAuth URL")
        }

        _ = await MainActor.run {
            NSWorkspace.shared.open(authURL)
        }

        let authCode: String
        do {
            authCode = try await server.waitForCode(timeoutSeconds: 180)
        } catch {
            await server.stop()
            throw error
        }
        await server.stop()

        let tokens = try await exchangeCodeForTokens(
            code: authCode,
            codeVerifier: codeVerifier,
            redirectURI: redirectURI,
            clientID: trimmedClientID,
            clientSecret: clientSecret
        )
        try keychain.setCodable(tokens, for: .googleOAuthTokens)
        return tokens
    }

    private func exchangeCodeForTokens(
        code: String,
        codeVerifier: String,
        redirectURI: String,
        clientID: String,
        clientSecret: String?
    ) async throws -> OAuthTokens {
        var params: [String: String] = [
            "code": code,
            "client_id": clientID,
            "code_verifier": codeVerifier,
            "redirect_uri": redirectURI,
            "grant_type": "authorization_code"
        ]
        if let secret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty {
            params["client_secret"] = secret
        }

        let tokenResponse = try await postTokenRequest(params: params)
        let email = try? await fetchUserEmail(accessToken: tokenResponse.access_token)
        return OAuthTokens(
            accessToken: tokenResponse.access_token,
            refreshToken: tokenResponse.refresh_token,
            expiresAt: Date().addingTimeInterval(TimeInterval(tokenResponse.expires_in)),
            email: email
        )
    }

    private func refreshAccessToken(
        refreshToken: String,
        clientID: String,
        clientSecret: String?,
        existingEmail: String?
    ) async throws -> OAuthTokens {
        var params: [String: String] = [
            "refresh_token": refreshToken,
            "client_id": clientID,
            "grant_type": "refresh_token"
        ]
        if let secret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty {
            params["client_secret"] = secret
        }

        let tokenResponse = try await postTokenRequest(params: params)
        return OAuthTokens(
            accessToken: tokenResponse.access_token,
            refreshToken: tokenResponse.refresh_token ?? refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(tokenResponse.expires_in)),
            email: existingEmail
        )
    }

    private struct TokenEndpointResponse: Decodable {
        let access_token: String
        let expires_in: Int
        let refresh_token: String?
        let token_type: String?
    }

    private func postTokenRequest(params: [String: String]) async throws -> TokenEndpointResponse {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formURLEncode(params).data(using: .utf8)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GoogleOAuthError.tokenExchangeFailed("No HTTP response")
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw GoogleOAuthError.tokenExchangeFailed("HTTP \(http.statusCode): \(body)")
        }
        return try JSONDecoder().decode(TokenEndpointResponse.self, from: data)
    }

    private func fetchUserEmail(accessToken: String) async throws -> String? {
        struct UserInfo: Decodable { let email: String? }
        var request = URLRequest(url: URL(string: "https://www.googleapis.com/oauth2/v2/userinfo")!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, _) = try await session.data(for: request)
        return try JSONDecoder().decode(UserInfo.self, from: data).email
    }

    private static func generateCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URLEncodedString()
    }

    private static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64URLEncodedString()
    }

    private static func formURLEncode(_ params: [String: String]) -> String {
        params.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? value
            return "\(k)=\(v)"
        }
        .joined(separator: "&")
    }
}

private final class LoopbackOAuthServer: @unchecked Sendable {
    private let expectedState: String
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.kindlesubstack.oauth.loopback")
    private var continuation: CheckedContinuation<String, Error>?
    private var completed = false

    init(expectedState: String) {
        self.expectedState = expectedState
    }

    func start() async throws -> UInt16 {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params, on: .any)
        self.listener = listener

        return try await withCheckedThrowingContinuation { cont in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let shouldResume = resumed.withLock { flag -> Bool in
                        guard !flag else { return false }
                        flag = true
                        return true
                    }
                    if shouldResume, let port = listener.port?.rawValue {
                        cont.resume(returning: port)
                    }
                case .failed(let error):
                    let shouldResume = resumed.withLock { flag -> Bool in
                        guard !flag else { return false }
                        flag = true
                        return true
                    }
                    if shouldResume {
                        cont.resume(throwing: GoogleOAuthError.listenerFailed(error.localizedDescription))
                    }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection: connection)
            }
            listener.start(queue: queue)
        }
    }

    func waitForCode(timeoutSeconds: TimeInterval) async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                if self.completed { return }
                self.continuation = cont
                self.queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                    guard !self.completed else { return }
                    self.completed = true
                    self.continuation?.resume(throwing: GoogleOAuthError.callbackTimeout)
                    self.continuation = nil
                }
            }
        }
    }

    func stop() async {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
        }
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            guard let self, let data, let requestText = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }

            let firstLine = requestText.components(separatedBy: "\r\n").first ?? ""
            let parts = firstLine.split(separator: " ")
            let path = parts.count >= 2 ? String(parts[1]) : "/"

            guard path.hasPrefix("/callback") else {
                let notFound = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(notFound.utf8), completion: .contentProcessed { _ in
                    connection.cancel()
                })
                return
            }

            let url = URL(string: "http://127.0.0.1\(path)")
            let items = URLComponents(url: url ?? URL(string: "http://127.0.0.1/")!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let code = items.first(where: { $0.name == "code" })?.value
            let state = items.first(where: { $0.name == "state" })?.value
            let oauthError = items.first(where: { $0.name == "error" })?.value

            let html: String
            if let oauthError {
                html = "<html><body><h2>Authorization Failed</h2><p>\(oauthError)</p><p>You may close this tab.</p></body></html>"
                self.finish(result: .failure(GoogleOAuthError.authorizationDenied(oauthError)))
            } else if state != self.expectedState {
                html = "<html><body><h2>State Mismatch</h2><p>Please try again.</p></body></html>"
                self.finish(result: .failure(GoogleOAuthError.authorizationDenied("State mismatch")))
            } else if let code {
                html = "<html><body style='font-family:-apple-system,sans-serif;padding:40px;text-align:center'><h2>KindleSubstack Connected!</h2><p>You can close this browser tab and return to KindleSubstack.</p></body></html>"
                self.finish(result: .success(code))
            } else {
                html = "<html><body><h2>Missing Authorization Code</h2></body></html>"
                self.finish(result: .failure(GoogleOAuthError.authorizationDenied("Missing code")))
            }

            let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n\(html)"
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }

    private func finish(result: Result<String, Error>) {
        guard !completed else { return }
        completed = true
        let cont = continuation
        continuation = nil
        switch result {
        case .success(let code): cont?.resume(returning: code)
        case .failure(let error): cont?.resume(throwing: error)
        }
    }
}

extension Data {
    public func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public init?(base64URLEncoded string: String) {
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        self.init(base64Encoded: base64)
    }
}

private extension CharacterSet {
    static let urlQueryValueAllowed: CharacterSet = {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=?")
        return allowed
    }()
}
