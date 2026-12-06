import Foundation

public enum MIMEMessageBuilder {
    public static func buildAttachmentEmail(
        from: String,
        to: String,
        subject: String,
        bodyText: String,
        attachmentData: Data,
        attachmentFileName: String,
        attachmentMIMEType: String
    ) -> Data {
        let boundary = "KindleSubstack_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        let dateHeader = dateFormatter.string(from: Date())

        let safeFileName = attachmentFileName.replacingOccurrences(of: "\"", with: "")
        let encodedSubject = encodeRFC2047IfNeeded(subject)

        var lines: [String] = []
        lines.append("From: \(from)")
        lines.append("To: \(to)")
        lines.append("Subject: \(encodedSubject)")
        lines.append("Date: \(dateHeader)")
        lines.append("MIME-Version: 1.0")
        lines.append("Content-Type: multipart/mixed; boundary=\"\(boundary)\"")
        lines.append("")
        lines.append("--\(boundary)")
        lines.append("Content-Type: text/plain; charset=\"utf-8\"")
        lines.append("Content-Transfer-Encoding: 7bit")
        lines.append("")
        lines.append(bodyText)
        lines.append("")
        lines.append("--\(boundary)")
        lines.append("Content-Type: \(attachmentMIMEType); name=\"\(safeFileName)\"")
        lines.append("Content-Disposition: attachment; filename=\"\(safeFileName)\"")
        lines.append("Content-Transfer-Encoding: base64")
        lines.append("")
        lines.append(wrapBase64(attachmentData.base64EncodedString()))
        lines.append("")
        lines.append("--\(boundary)--")
        lines.append("")

        let rawString = lines.joined(separator: "\r\n")
        return Data(rawString.utf8)
    }

    private static func wrapBase64(_ base64: String, lineLength: Int = 76) -> String {
        var result: [String] = []
        result.reserveCapacity((base64.count / lineLength) + 1)
        var index = base64.startIndex
        while index < base64.endIndex {
            let nextIndex = base64.index(index, offsetBy: lineLength, limitedBy: base64.endIndex) ?? base64.endIndex
            result.append(String(base64[index..<nextIndex]))
            index = nextIndex
        }
        return result.joined(separator: "\r\n")
    }

    private static func encodeRFC2047IfNeeded(_ value: String) -> String {
        let isASCII = value.unicodeScalars.allSatisfy { $0.isASCII }
        if isASCII { return value }
        let encoded = Data(value.utf8).base64EncodedString()
        return "=?UTF-8?B?\(encoded)?="
    }
}
