import Foundation

public enum MIMEEmailParser {
    public static func parseNewsletter(
        rawMessage: Data,
        uid: String,
        onlyNewsletters: Bool = true
    ) -> NewsletterArticle? {
        guard let rawString = String(data: rawMessage, encoding: .utf8)
            ?? String(data: rawMessage, encoding: .isoLatin1) else {
            return nil
        }

        let normalized = rawString
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let (headerBlock, bodyBlock) = splitHeadersAndBody(normalized)
        let headers = parseHeaders(headerBlock)

        let subject = decodeRFC2047(headerValue("Subject", in: headers) ?? "(Untitled Issue)")
        let fromHeader = decodeRFC2047(headerValue("From", in: headers) ?? "Newsletter")
        let messageID = headerValue("Message-ID", in: headers) ?? uid
        let date = parseDate(headerValue("Date", in: headers))
        let hasListHeaders = headerValue("List-Unsubscribe", in: headers) != nil
            || headerValue("List-Id", in: headers) != nil

        var htmlBody = ""
        var plainBody = ""
        var cidImages: [String: (mimeType: String, data: Data)] = [:]

        extractParts(
            headers: headers,
            body: bodyBlock,
            html: &htmlBody,
            plain: &plainBody,
            cidImages: &cidImages
        )

        if htmlBody.isEmpty && plainBody.isEmpty {
            return nil
        }

        // Resolve inline cid: images into data: URIs so EPUBImageBundler embeds them
        if !cidImages.isEmpty && !htmlBody.isEmpty {
            htmlBody = resolveCIDImages(in: htmlBody, cidImages: cidImages)
        }

        let headersText = headers.map { "\($0.name): \($0.value)" }.joined(separator: "\n")
        let platform = NewsletterFilter.detectPlatform(
            sender: fromHeader,
            headersText: headersText,
            rawHTML: htmlBody
        )

        if onlyNewsletters {
            let looksLikeNewsletter = platform != .other
                || hasListHeaders
                || htmlBody.localizedCaseInsensitiveContains("unsubscribe")
                || htmlBody.localizedCaseInsensitiveContains("view in browser")
                || htmlBody.localizedCaseInsensitiveContains("read in browser")
            guard looksLikeNewsletter else {
                return nil
            }
        }

        let cleaned = HTMLCleaner.clean(html: htmlBody, plainTextFallback: plainBody)
        let promoCheck = NewsletterFilter.evaluate(
            subject: subject,
            plainTextBody: cleaned.plainText,
            sender: fromHeader,
            platform: platform,
            hasListHeaders: hasListHeaders
        )

        let (publication, author) = parsePublicationAndAuthor(from: fromHeader)
        let id = "imap-\(uid)-\(abs(messageID.hashValue))"

        return NewsletterArticle(
            id: id,
            threadId: messageID,
            platform: platform,
            publication: publication,
            author: author,
            title: subject,
            subtitle: nil,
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

    // MARK: - Header & MIME Parsing

    private struct Header {
        let name: String
        let value: String
    }

    private static func splitHeadersAndBody(_ text: String) -> (String, String) {
        if let range = text.range(of: "\n\n") {
            return (String(text[..<range.lowerBound]), String(text[range.upperBound...]))
        }
        return (text, "")
    }

    private static func parseHeaders(_ block: String) -> [Header] {
        var unfoldedLines: [String] = []
        for line in block.components(separatedBy: "\n") {
            if (line.hasPrefix(" ") || line.hasPrefix("\t")), let last = unfoldedLines.popLast() {
                unfoldedLines.append(last + " " + line.trimmingCharacters(in: .whitespaces))
            } else {
                unfoldedLines.append(line)
            }
        }

        return unfoldedLines.compactMap { line in
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            return Header(name: name, value: value)
        }
    }

    private static func headerValue(_ name: String, in headers: [Header]) -> String? {
        headers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    private static func extractParts(
        headers: [Header],
        body: String,
        html: inout String,
        plain: inout String,
        cidImages: inout [String: (mimeType: String, data: Data)]
    ) {
        let contentType = headerValue("Content-Type", in: headers) ?? "text/plain"
        let mimeType = contentType.split(separator: ";").first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? "text/plain"

        if mimeType.hasPrefix("multipart/"), let boundary = extractParameter("boundary", from: contentType) {
            let delimiter = "--\(boundary)"
            let segments = body.components(separatedBy: delimiter)
            for segment in segments.dropFirst() {
                let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty || trimmed.hasPrefix("--") { continue }
                let cleanSegment = segment.hasPrefix("\n") ? String(segment.dropFirst()) : segment
                let (partHeadersBlock, partBody) = splitHeadersAndBody(cleanSegment)
                let partHeaders = parseHeaders(partHeadersBlock)
                extractParts(
                    headers: partHeaders,
                    body: partBody,
                    html: &html,
                    plain: &plain,
                    cidImages: &cidImages
                )
            }
            return
        }

        let transferEncoding = (headerValue("Content-Transfer-Encoding", in: headers) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let charset = extractParameter("charset", from: contentType)?.lowercased() ?? "utf-8"

        if mimeType.hasPrefix("image/"),
           let rawCID = headerValue("Content-ID", in: headers) {
            let cid = rawCID
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
            if let data = decodeBodyData(body, transferEncoding: transferEncoding), !cid.isEmpty {
                cidImages[cid] = (mimeType: mimeType, data: data)
            }
            return
        }

        guard mimeType == "text/html" || mimeType == "text/plain" else {
            return
        }

        let decodedText = decodeBodyString(body, transferEncoding: transferEncoding, charset: charset)
        if mimeType == "text/html" && html.isEmpty {
            html = decodedText
        } else if mimeType == "text/plain" && plain.isEmpty {
            plain = decodedText
        }
    }

    private static func extractParameter(_ name: String, from header: String) -> String? {
        let pattern = "(?i)\\b\(NSRegularExpression.escapedPattern(for: name))\\s*=\\s*(?:\"([^\"]*)\"|([^;\\s]+))"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: header, range: NSRange(header.startIndex..., in: header)) else {
            return nil
        }
        if let r1 = Range(match.range(at: 1), in: header) {
            return String(header[r1])
        }
        if let r2 = Range(match.range(at: 2), in: header) {
            return String(header[r2])
        }
        return nil
    }

    private static func decodeBodyData(_ body: String, transferEncoding: String) -> Data? {
        switch transferEncoding {
        case "base64":
            return Data(base64Encoded: body, options: .ignoreUnknownCharacters)
        case "quoted-printable":
            return decodeQuotedPrintableData(body)
        default:
            return body.data(using: .utf8)
        }
    }

    private static func decodeBodyString(_ body: String, transferEncoding: String, charset: String) -> String {
        guard let data = decodeBodyData(body, transferEncoding: transferEncoding) else {
            return body
        }
        let encoding: String.Encoding = (charset.contains("iso-8859-1") || charset.contains("latin1"))
            ? .isoLatin1
            : .utf8
        return String(data: data, encoding: encoding)
            ?? String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? body
    }

    private static func decodeQuotedPrintableData(_ input: String) -> Data {
        let joined = input.replacingOccurrences(of: "=\n", with: "")
        var bytes: [UInt8] = []
        let utf8 = Array(joined.utf8)
        var i = 0
        while i < utf8.count {
            if utf8[i] == 0x3D /* '=' */, i + 2 < utf8.count {
                let hexStr = String(bytes: [utf8[i + 1], utf8[i + 2]], encoding: .ascii) ?? ""
                if let byte = UInt8(hexStr, radix: 16) {
                    bytes.append(byte)
                    i += 3
                    continue
                }
            }
            bytes.append(utf8[i])
            i += 1
        }
        return Data(bytes)
    }

    private static func decodeRFC2047(_ input: String) -> String {
        guard input.contains("=?") else { return input }
        let pattern = #"=\?([^?]+)\?([BbQq])\?([^?]*)\?="#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }

        var result = input
        // Collapse whitespace between adjacent encoded words
        result = result.replacingOccurrences(of: #"\?=\s+=\?"#, with: "?==?", options: .regularExpression)

        let matches = regex.matches(in: result, range: NSRange(result.startIndex..., in: result))
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: result),
                  let charsetRange = Range(match.range(at: 1), in: result),
                  let encRange = Range(match.range(at: 2), in: result),
                  let payloadRange = Range(match.range(at: 3), in: result) else {
                continue
            }
            let charset = String(result[charsetRange]).lowercased()
            let enc = String(result[encRange]).uppercased()
            let payload = String(result[payloadRange])

            let decodedData: Data?
            if enc == "B" {
                decodedData = Data(base64Encoded: payload, options: .ignoreUnknownCharacters)
            } else {
                let qp = payload.replacingOccurrences(of: "_", with: " ")
                decodedData = decodeQuotedPrintableData(qp)
            }

            if let data = decodedData {
                let strEnc: String.Encoding = charset.contains("iso-8859-1") ? .isoLatin1 : .utf8
                if let decoded = String(data: data, encoding: strEnc) ?? String(data: data, encoding: .utf8) {
                    result.replaceSubrange(fullRange, with: decoded)
                }
            }
        }
        return result
    }

    private static func resolveCIDImages(
        in html: String,
        cidImages: [String: (mimeType: String, data: Data)]
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"(?is)src\s*=\s*(["'])cid:([^"']+)\1"#) else {
            return html
        }
        var result = html
        let matches = regex.matches(in: result, range: NSRange(result.startIndex..., in: result))
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: result),
                  let cidRange = Range(match.range(at: 2), in: result) else {
                continue
            }
            let cid = String(result[cidRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let img = cidImages[cid] {
                let dataURI = "data:\(img.mimeType);base64,\(img.data.base64EncodedString())"
                result.replaceSubrange(fullRange, with: "src=\"\(dataURI)\"")
            }
        }
        return result
    }

    private static func parseDate(_ dateHeader: String?) -> Date {
        guard let dateHeader else { return Date() }
        let cleaned = dateHeader.replacingOccurrences(of: #"\s*\([^)]*\)\s*$"#, with: "", options: .regularExpression)
        let formats = [
            "EEE, dd MMM yyyy HH:mm:ss Z",
            "dd MMM yyyy HH:mm:ss Z",
            "EEE, d MMM yyyy HH:mm:ss Z",
            "d MMM yyyy HH:mm:ss Z",
            "EEE, dd MMM yyyy HH:mm:ss z"
        ]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for fmt in formats {
            formatter.dateFormat = fmt
            if let parsed = formatter.date(from: cleaned) {
                return parsed
            }
        }
        return Date()
    }

    private static func parsePublicationAndAuthor(from fromHeader: String) -> (publication: String, author: String) {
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

        return (displayName.isEmpty ? "Newsletter" : displayName, displayName)
    }
}
