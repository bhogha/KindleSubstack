import Foundation

public enum GmailAPIError: Error, LocalizedError {
    case httpError(Int, String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .httpError(let code, let body):
            return "Gmail API error (\(code)): \(body)"
        case .invalidResponse:
            return "Invalid response from Gmail API."
        }
    }
}

public actor GmailAPIClient {
    private let session: URLSession
    private let baseURL = URL(string: "https://gmail.googleapis.com/gmail/v1/users/me")!

    public init(session: URLSession = .shared) {
        self.session = session
    }

    private struct MessageListResponse: Decodable {
        struct MessageRef: Decodable {
            let id: String
            let threadId: String?
        }
        let messages: [MessageRef]?
        let nextPageToken: String?
    }

    private struct MessageDetailResponse: Decodable {
        struct Header: Decodable {
            let name: String
            let value: String
        }
        struct Body: Decodable {
            let data: String?
            let size: Int?
        }
        struct Part: Decodable {
            let mimeType: String?
            let headers: [Header]?
            let body: Body?
            let parts: [Part]?
        }
        let id: String
        let threadId: String?
        let internalDate: String?
        let snippet: String?
        let payload: Part?
    }

    public func fetchSubstackNewsletters(
        accessToken: String,
        query: String = "substack.com newer_than:7d",
        maxResults: Int = 50
    ) async throws -> [NewsletterArticle] {
        var messageRefs: [MessageListResponse.MessageRef] = []
        var pageToken: String? = nil

        repeat {
            var components = URLComponents(url: baseURL.appendingPathComponent("messages"), resolvingAgainstBaseURL: false)!
            var items = [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "maxResults", value: String(min(100, maxResults - messageRefs.count)))
            ]
            if let pageToken {
                items.append(URLQueryItem(name: "pageToken", value: pageToken))
            }
            components.queryItems = items

            var request = URLRequest(url: components.url!)
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

            let (data, response) = try await session.data(for: request)
            try validate(response: response, data: data)

            let list = try JSONDecoder().decode(MessageListResponse.self, from: data)
            if let msgs = list.messages {
                messageRefs.append(contentsOf: msgs)
            }
            pageToken = list.nextPageToken
        } while pageToken != nil && messageRefs.count < maxResults

        var articles: [NewsletterArticle] = []
        for ref in messageRefs {
            if let article = try await fetchSingleArticle(id: ref.id, accessToken: accessToken) {
                articles.append(article)
            }
        }

        return articles.sorted { $0.date > $1.date }
    }

    private func fetchSingleArticle(id: String, accessToken: String) async throws -> NewsletterArticle? {
        var components = URLComponents(url: baseURL.appendingPathComponent("messages/\(id)"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "format", value: "full")]

        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)

        let detail = try JSONDecoder().decode(MessageDetailResponse.self, from: data)
        let headers = detail.payload?.headers ?? []

        let subject = headerValue("Subject", in: headers) ?? "(Untitled Issue)"
        let fromHeader = headerValue("From", in: headers) ?? "Substack"
        let date = parseDate(
            dateHeader: headerValue("Date", in: headers),
            internalDateMs: detail.internalDate
        )

        var htmlBody = ""
        var plainBody = ""
        if let payload = detail.payload {
            extractBodies(from: payload, html: &htmlBody, plain: &plainBody)
        }

        let cleaned = HTMLCleaner.clean(html: htmlBody, plainTextFallback: plainBody)
        let headersText = headers.map { "\($0.name): \($0.value)" }.joined(separator: "\n")
        let platform = NewsletterFilter.detectPlatform(
            sender: fromHeader,
            headersText: headersText,
            rawHTML: htmlBody
        )
        let hasListHeaders = headerValue("List-Unsubscribe", in: headers) != nil
            || headerValue("List-Id", in: headers) != nil

        let promoCheck = NewsletterFilter.evaluate(
            subject: subject,
            plainTextBody: cleaned.plainText,
            sender: fromHeader,
            platform: platform,
            hasListHeaders: hasListHeaders
        )

        let (publication, author) = parsePublicationAndAuthor(from: fromHeader)

        return NewsletterArticle(
            id: detail.id,
            threadId: detail.threadId ?? "",
            platform: platform,
            publication: publication,
            author: author,
            title: subject,
            subtitle: detail.snippet,
            date: date,
            rawHTML: htmlBody,
            rawPlain: plainBody,
            cleanedXHTMLBody: cleaned.xhtmlBody,
            plainTextSummary: String(cleaned.plainText.prefix(280)),
            webURL: cleaned.extractedWebURL,
            isPromotional: promoCheck.isPromotional,
            promotionReason: promoCheck.reason,
            isIncluded: !promoCheck.isPromotional
        )
    }

    public func sendDigest(
        accessToken: String,
        from: String,
        to: String,
        subject: String,
        bodyText: String,
        attachmentData: Data,
        attachmentFileName: String,
        attachmentMIMEType: String
    ) async throws -> String {
        let rawMIME = MIMEMessageBuilder.buildAttachmentEmail(
            from: from,
            to: to,
            subject: subject,
            bodyText: bodyText,
            attachmentData: attachmentData,
            attachmentFileName: attachmentFileName,
            attachmentMIMEType: attachmentMIMEType
        )

        let payload: [String: String] = ["raw": rawMIME.base64URLEncodedString()]
        var request = URLRequest(url: baseURL.appendingPathComponent("messages/send"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)

        struct SendResponse: Decodable { let id: String }
        let sent = try JSONDecoder().decode(SendResponse.self, from: data)
        return sent.id
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw GmailAPIError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw GmailAPIError.httpError(http.statusCode, text)
        }
    }

    private func headerValue(_ name: String, in headers: [MessageDetailResponse.Header]) -> String? {
        headers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    private func extractBodies(from part: MessageDetailResponse.Part, html: inout String, plain: inout String) {
        let mime = (part.mimeType ?? "").lowercased()
        if let encoded = part.body?.data, let data = Data(base64URLEncoded: encoded),
           let decoded = String(data: data, encoding: .utf8) {
            if mime == "text/html" && html.isEmpty {
                html = decoded
            } else if mime == "text/plain" && plain.isEmpty {
                plain = decoded
            }
        }
        if let subparts = part.parts {
            for sub in subparts {
                extractBodies(from: sub, html: &html, plain: &plain)
            }
        }
    }

    private func parseDate(dateHeader: String?, internalDateMs: String?) -> Date {
        if let msString = internalDateMs, let ms = Double(msString) {
            return Date(timeIntervalSince1970: ms / 1000.0)
        }
        if let dateHeader {
            let formats = [
                "EEE, dd MMM yyyy HH:mm:ss Z",
                "dd MMM yyyy HH:mm:ss Z",
                "EEE, d MMM yyyy HH:mm:ss Z"
            ]
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            for fmt in formats {
                formatter.dateFormat = fmt
                if let parsed = formatter.date(from: dateHeader) {
                    return parsed
                }
            }
        }
        return Date()
    }

    private func parsePublicationAndAuthor(from fromHeader: String) -> (publication: String, author: String) {
        // e.g. "Stratechery <stratechery@substack.com>" or "\"Ben Thompson from Stratechery\" <foo@substack.com>"
        let displayName: String
        if let ltIndex = fromHeader.firstIndex(of: "<") {
            displayName = String(fromHeader[..<ltIndex])
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        } else {
            displayName = fromHeader.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if let range = displayName.range(of: " from ", options: .caseInsensitive) {
            let author = String(displayName[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let pub = String(displayName[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            return (pub.isEmpty ? displayName : pub, author)
        }

        return (displayName.isEmpty ? "Substack" : displayName, displayName)
    }
}
