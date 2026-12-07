import Foundation

public enum IMAPError: Error, LocalizedError {
    case notConfigured
    case loginFailed(String)
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "IMAP server settings or password are missing."
        case .loginFailed(let detail):
            return "IMAP login failed: \(detail)"
        case .commandFailed(let detail):
            return "IMAP error: \(detail)"
        }
    }
}

public actor IMAPClient {
    public init() {}

    public func testConnection(config: IMAPSMTPConfig, password: String) async throws {
        guard config.isConfigured, !password.isEmpty else {
            throw IMAPError.notConfigured
        }
        let socket = AsyncStreamSocket(
            host: config.imapHost.trimmingCharacters(in: .whitespacesAndNewlines),
            port: config.imapPort,
            useTLS: config.imapUseTLS
        )
        defer { socket.close() }

        _ = try await readGreeting(socket: socket)
        try await login(socket: socket, username: config.effectiveUsername, password: password)
        let mailbox = config.mailbox.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "INBOX" : config.mailbox
        _ = try await sendCommand(socket: socket, tag: "a002", command: "SELECT \"\(escapeIMAPString(mailbox))\"")
        _ = try? await sendCommand(socket: socket, tag: "a003", command: "LOGOUT")
    }

    public func fetchNewsletters(
        config: IMAPSMTPConfig,
        password: String,
        lookbackDays: Int,
        maxResults: Int = 50
    ) async throws -> [NewsletterArticle] {
        guard config.isConfigured, !password.isEmpty else {
            throw IMAPError.notConfigured
        }

        let socket = AsyncStreamSocket(
            host: config.imapHost.trimmingCharacters(in: .whitespacesAndNewlines),
            port: config.imapPort,
            useTLS: config.imapUseTLS
        )
        defer { socket.close() }

        _ = try await readGreeting(socket: socket)
        try await login(socket: socket, username: config.effectiveUsername, password: password)

        let mailbox = config.mailbox.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "INBOX" : config.mailbox
        _ = try await sendCommand(socket: socket, tag: "a002", command: "SELECT \"\(escapeIMAPString(mailbox))\"")

        let cutoffDate = Calendar.current.date(byAdding: .day, value: -max(1, lookbackDays), to: Date()) ?? Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd-MMM-yyyy"
        let sinceStr = formatter.string(from: cutoffDate)

        let searchLines = try await sendCommand(socket: socket, tag: "a003", command: "UID SEARCH SINCE \(sinceStr)")
        let uids = parseSearchUIDs(from: searchLines)
        let recentUIDs = Array(uids.reversed().prefix(maxResults))

        var articles: [NewsletterArticle] = []
        var cmdIndex = 4

        for uid in recentUIDs {
            let tag = String(format: "a%03d", cmdIndex)
            cmdIndex += 1
            if let rawData = try await fetchRawMessage(socket: socket, tag: tag, uid: uid),
               let article = MIMEEmailParser.parseNewsletter(rawMessage: rawData, uid: uid, onlyNewsletters: true) {
                articles.append(article)
            }
        }

        let logoutTag = String(format: "a%03d", cmdIndex)
        _ = try? await sendCommand(socket: socket, tag: logoutTag, command: "LOGOUT")

        return articles.sorted { $0.date > $1.date }
    }

    // MARK: - IMAP Protocol Helpers

    private func readGreeting(socket: AsyncStreamSocket) async throws -> String {
        let line = try await socket.readLine()
        if line.uppercased().hasPrefix("* BYE") || line.uppercased().hasPrefix("* NO") {
            throw IMAPError.commandFailed(line)
        }
        return line
    }

    private func login(socket: AsyncStreamSocket, username: String, password: String) async throws {
        do {
            _ = try await sendCommand(
                socket: socket,
                tag: "a001",
                command: "LOGIN \"\(escapeIMAPString(username))\" \"\(escapeIMAPString(password))\""
            )
        } catch {
            throw IMAPError.loginFailed(error.localizedDescription)
        }
    }

    private func sendCommand(socket: AsyncStreamSocket, tag: String, command: String) async throws -> [String] {
        try await socket.write("\(tag) \(command)\r\n")
        var lines: [String] = []
        while true {
            let line = try await socket.readLine()
            if line.hasPrefix("\(tag) ") {
                let upper = line.uppercased()
                if upper.hasPrefix("\(tag.uppercased()) OK") {
                    return lines
                } else {
                    throw IMAPError.commandFailed(line)
                }
            }
            lines.append(line)
        }
    }

    private func fetchRawMessage(socket: AsyncStreamSocket, tag: String, uid: String) async throws -> Data? {
        try await socket.write("\(tag) UID FETCH \(uid) (BODY.PEEK[])\r\n")
        var messageData: Data? = nil

        while true {
            let line = try await socket.readLine()
            if line.hasPrefix("\(tag) ") {
                let upper = line.uppercased()
                if upper.hasPrefix("\(tag.uppercased()) OK") {
                    return messageData
                } else {
                    return nil
                }
            }

            if let literalCount = parseLiteralByteCount(from: line) {
                let literalBytes = try await socket.readExactBytes(literalCount)
                messageData = literalBytes
                // Consume trailing line (typically ")") after literal
                let trailing = try await socket.readLine()
                if trailing.hasPrefix("\(tag) ") {
                    return messageData
                }
            }
        }
    }

    private func parseLiteralByteCount(from line: String) -> Int? {
        guard line.hasSuffix("}"), let openBrace = line.lastIndex(of: "{") else {
            return nil
        }
        let numStr = String(line[line.index(after: openBrace)..<line.index(before: line.endIndex)])
        return Int(numStr)
    }

    private func parseSearchUIDs(from lines: [String]) -> [String] {
        var uids: [String] = []
        for line in lines {
            if line.uppercased().hasPrefix("* SEARCH") {
                let parts = line.dropFirst("* SEARCH".count)
                    .split(separator: " ")
                    .map(String.init)
                    .filter { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
                uids.append(contentsOf: parts)
            }
        }
        return uids
    }

    private func escapeIMAPString(_ input: String) -> String {
        input
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
