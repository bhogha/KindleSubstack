import Foundation
import XCTest
@testable import KindleSubstackCore

final class MIMEMessageBuilderTests: XCTestCase {
    func testBuildsMultipartAttachmentEmail() {
        let raw = MIMEMessageBuilder.buildAttachmentEmail(
            from: "sender@example.com",
            to: "reader@kindle.com",
            subject: "Weekly Digest: 5-11 December 2026",
            bodyText: "Weekly digest attached.",
            attachmentData: Data("fake-epub".utf8),
            attachmentFileName: "Weekly Digest: 5-11 December 2026.epub",
            attachmentMIMEType: "application/epub+zip"
        )

        let text = String(data: raw, encoding: .utf8) ?? ""
        XCTAssertTrue(text.contains("From: sender@example.com"))
        XCTAssertTrue(text.contains("To: reader@kindle.com"))
        XCTAssertTrue(text.contains("Content-Type: multipart/mixed; boundary="))
        XCTAssertTrue(text.contains("Content-Type: application/epub+zip; name=\"Weekly Digest: 5-11 December 2026.epub\""))
        XCTAssertTrue(text.contains("Content-Transfer-Encoding: base64"))
    }
}
