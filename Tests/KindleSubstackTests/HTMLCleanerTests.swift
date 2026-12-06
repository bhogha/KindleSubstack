import Foundation
import XCTest
@testable import KindleSubstackCore

final class HTMLCleanerTests: XCTestCase {
    func testUnwrapsSubstackRedirectAndStripsTrackingParams() {
        let payload = #"{"e":"https://example.com/article?utm_source=substack&utm_medium=email&id=42&r=abc123"}"#
        let encoded = Data(payload.utf8).base64URLEncodedString()
        let redirectURL = "https://substack.com/redirect/2/\(encoded).sig123"

        let unwrapped = HTMLCleaner.unwrapSubstackURL(redirectURL)
        XCTAssertEqual(unwrapped, "https://example.com/article?id=42")
    }

    func testCleansEmailChromeTrackersAndSelfClosesXHTML() {
        let payload = #"{"e":"https://stratechery.com/2026/post?utm_campaign=weekly"}"#
        let encoded = Data(payload.utf8).base64URLEncodedString()

        let rawHTML = """
        <html>
        <head><style>body { color: red; }</style></head>
        <body>
          <div style="display:none;mso-hide:all">Hidden preheader text</div>
          <p><a href="https://example.substack.com/p/my-post">View in browser</a></p>
          <h1>Deep Dive into E-Ink</h1>
          <p>First paragraph with <a href="https://substack.com/redirect/\(encoded)">a clean link</a>.<br>Second line.</p>
          <img src="https://open.substack.com/open/12345.gif" width="1" height="1">
          <img src="https://cdn.example.com/diagram.png" alt="Diagram">
          <p><a href="https://substack.com/unsubscribe">Unsubscribe</a></p>
        </body>
        </html>
        """

        let cleaned = HTMLCleaner.clean(html: rawHTML)

        XCTAssertFalse(cleaned.xhtmlBody.contains("color: red"))
        XCTAssertFalse(cleaned.xhtmlBody.contains("Hidden preheader text"))
        XCTAssertFalse(cleaned.xhtmlBody.contains("open.substack.com"))
        XCTAssertFalse(cleaned.xhtmlBody.contains("Unsubscribe"))
        XCTAssertFalse(cleaned.xhtmlBody.contains("View in browser"))
        XCTAssertFalse(cleaned.xhtmlBody.contains("utm_campaign"))
        XCTAssertTrue(cleaned.xhtmlBody.contains("href=\"https://stratechery.com/2026/post\""))
        XCTAssertTrue(cleaned.xhtmlBody.contains("<br/>"))
        XCTAssertTrue(cleaned.xhtmlBody.contains("<img src=\"https://cdn.example.com/diagram.png\" alt=\"Diagram\"/>"))
        XCTAssertEqual(cleaned.extractedWebURL?.absoluteString, "https://example.substack.com/p/my-post")
    }
}
