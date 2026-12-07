import Foundation

public enum SocketError: Error, LocalizedError {
    case connectionClosed
    case invalidData
    case timeout
    case protocolError(String)

    public var errorDescription: String? {
        switch self {
        case .connectionClosed:
            return "Connection closed by remote server."
        case .invalidData:
            return "Received invalid UTF-8 data from server."
        case .timeout:
            return "Network operation timed out."
        case .protocolError(let detail):
            return detail
        }
    }
}

/// Lightweight buffered async TCP/TLS socket backed by `URLSessionStreamTask`.
/// Supports both implicit TLS (e.g. IMAPS 993, SMTPS 465) and mid-stream STARTTLS (e.g. SMTP 587).
final class AsyncStreamSocket: @unchecked Sendable {
    private let session: URLSession
    private let task: URLSessionStreamTask
    private var buffer = Data()
    private let timeout: TimeInterval

    init(host: String, port: Int, useTLS: Bool, timeout: TimeInterval = 25) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = max(timeout, 60)
        self.session = URLSession(configuration: config)
        self.task = self.session.streamTask(withHostName: host, port: port)
        self.timeout = timeout
        if useTLS {
            self.task.startSecureConnection()
        }
        self.task.resume()
    }

    func upgradeToTLS() {
        task.startSecureConnection()
    }

    func close() {
        task.closeRead()
        task.closeWrite()
        task.cancel()
        session.invalidateAndCancel()
    }

    func write(_ string: String) async throws {
        guard let data = string.data(using: .utf8) else {
            throw SocketError.invalidData
        }
        try await write(data)
    }

    func write(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            task.write(data, timeout: timeout) { error in
                if let error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume()
                }
            }
        }
    }

    /// Reads until `\n` (strips trailing `\r\n` or `\n`).
    func readLine() async throws -> String {
        let newline = Data([0x0A])
        while true {
            if let range = buffer.range(of: newline) {
                var lineData = buffer.subdata(in: 0..<range.lowerBound)
                buffer.removeSubrange(0..<range.upperBound)
                if lineData.last == 0x0D {
                    lineData.removeLast()
                }
                return String(data: lineData, encoding: .utf8)
                    ?? String(data: lineData, encoding: .isoLatin1)
                    ?? ""
            }
            try await fillBuffer()
        }
    }

    /// Reads an exact number of raw bytes.
    func readExactBytes(_ count: Int) async throws -> Data {
        while buffer.count < count {
            try await fillBuffer()
        }
        let result = buffer.subdata(in: 0..<count)
        buffer.removeSubrange(0..<count)
        return result
    }

    private func fillBuffer() async throws {
        let chunk: Data = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            task.readData(ofMinLength: 1, maxLength: 65_536, timeout: timeout) { data, atEOF, error in
                if let error {
                    cont.resume(throwing: error)
                    return
                }
                if let data, !data.isEmpty {
                    cont.resume(returning: data)
                } else if atEOF {
                    cont.resume(throwing: SocketError.connectionClosed)
                } else {
                    cont.resume(throwing: SocketError.connectionClosed)
                }
            }
        }
        buffer.append(chunk)
    }
}
