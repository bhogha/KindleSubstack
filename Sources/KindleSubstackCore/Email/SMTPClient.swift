import Foundation

public enum SMTPError: Error, LocalizedError {
    case notConfigured
    case authFailed(String)
    case commandFailed(Int, String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "SMTP server settings or password are missing."
        case .authFailed(let detail):
            return "SMTP authentication failed: \(detail)"
        case .commandFailed(let code, let detail):
            return "SMTP error (\(code)): \(detail)"
        }
    }
}

public actor SMTPClient {
    public init() {}

    public func testConnection(config: IMAPSMTPConfig, password: String) async throws {
        guard config.isConfigured, !password.isEmpty else {
            throw SMTPError.notConfigured
        }
        let socket = try await openAuthenticatedSocket(config: config, password: password)
        defer { socket.close() }
        _ = try? await sendCommand(socket: socket, command: "QUIT", expectedCode: 221)
    }

    public func sendDigest(
        config: IMAPSMTPConfig,
        password: String,
        to: String,
        subject: String,
        bodyText: String,
        attachmentData: Data,
        attachmentFileName: String,
        attachmentMIMEType: String
    ) async throws {
        guard config.isConfigured, !password.isEmpty else {
            throw SMTPError.notConfigured
        }

        let fromEmail = config.email.trimmingCharacters(in: .whitespacesAndNewlines)
        let toEmail = to.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawMIME = MIMEMessageBuilder.buildAttachmentEmail(
            from: fromEmail,
            to: toEmail,
            subject: subject,
            bodyText: bodyText,
            attachmentData: attachmentData,
            attachmentFileName: attachmentFileName,
            attachmentMIMEType: attachmentMIMEType
        )

        let socket = try await openAuthenticatedSocket(config: config, password: password)
        defer { socket.close() }

        _ = try await sendCommand(socket: socket, command: "MAIL FROM:<\(fromEmail)>", expectedCode: 250)
        _ = try await sendCommand(socket: socket, command: "RCPT TO:<\(toEmail)>", expectedCode: 250)
        _ = try await sendCommand(socket: socket, command: "DATA", expectedCode: 354)

        let dotStuffed = dotStuffMIME(rawMIME)
        try await socket.write(dotStuffed)
        try await socket.write("\r\n.\r\n")
        _ = try await readResponse(socket: socket, expectedCode: 250)

        _ = try? await sendCommand(socket: socket, command: "QUIT", expectedCode: 221)
    }

    // MARK: - SMTP Protocol Helpers

    private func openAuthenticatedSocket(config: IMAPSMTPConfig, password: String) async throws -> AsyncStreamSocket {
        let host = config.smtpHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let useImplicitTLS = config.smtpUseTLS && config.smtpPort != 587
        let socket = AsyncStreamSocket(host: host, port: config.smtpPort, useTLS: useImplicitTLS)

        do {
            _ = try await readResponse(socket: socket, expectedCode: 220)
            var ehloLines = try await sendCommand(socket: socket, command: "EHLO localhost", expectedCode: 250)

            if config.smtpUseTLS && !useImplicitTLS {
                _ = try await sendCommand(socket: socket, command: "STARTTLS", expectedCode: 220)
                socket.upgradeToTLS()
                ehloLines = try await sendCommand(socket: socket, command: "EHLO localhost", expectedCode: 250)
            }

            try await authenticate(
                socket: socket,
                username: config.effectiveUsername,
                password: password,
                ehloCapabilities: ehloLines.joined(separator: " ").uppercased()
            )
            return socket
        } catch {
            socket.close()
            throw error
        }
    }

    private func authenticate(
        socket: AsyncStreamSocket,
        username: String,
        password: String,
        ehloCapabilities: String
    ) async throws {
        if ehloCapabilities.contains("PLAIN") || !ehloCapabilities.contains("LOGIN") {
            let authPayload = "\0\(username)\0\(password)"
            let b64 = Data(authPayload.utf8).base64EncodedString()
            do {
                _ = try await sendCommand(socket: socket, command: "AUTH PLAIN \(b64)", expectedCode: 235)
                return
            } catch {
                if !ehloCapabilities.contains("LOGIN") {
                    throw SMTPError.authFailed(error.localizedDescription)
                }
            }
        }

        // Fallback to AUTH LOGIN
        do {
            _ = try await sendCommand(socket: socket, command: "AUTH LOGIN", expectedCode: 334)
            _ = try await sendCommand(socket: socket, command: Data(username.utf8).base64EncodedString(), expectedCode: 334)
            _ = try await sendCommand(socket: socket, command: Data(password.utf8).base64EncodedString(), expectedCode: 235)
        } catch {
            throw SMTPError.authFailed(error.localizedDescription)
        }
    }

    private func sendCommand(socket: AsyncStreamSocket, command: String, expectedCode: Int) async throws -> [String] {
        try await socket.write("\(command)\r\n")
        return try await readResponse(socket: socket, expectedCode: expectedCode)
    }

    private func readResponse(socket: AsyncStreamSocket, expectedCode: Int) async throws -> [String] {
        var lines: [String] = []
        while true {
            let line = try await socket.readLine()
            lines.append(line)
            guard line.count >= 3, let code = Int(line.prefix(3)) else {
                throw SMTPError.commandFailed(-1, line)
            }
            let separator = line.count > 3 ? line[line.index(line.startIndex, offsetBy: 3)] : " "
            if separator == "-" {
                continue
            }
            if code != expectedCode {
                throw SMTPError.commandFailed(code, lines.joined(separator: " | "))
            }
            return lines
        }
    }

    private func dotStuffMIME(_ data: Data) -> Data {
        guard let str = String(data: data, encoding: .utf8) else { return data }
        let normalized = str
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n", with: "\r\n")
        let stuffed = normalized.replacingOccurrences(of: "\r\n.", with: "\r\n..")
        return Data(stuffed.utf8)
    }
}
