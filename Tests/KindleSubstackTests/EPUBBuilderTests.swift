import Foundation
import XCTest
@testable import KindleSubstackCore

final class EPUBBuilderTests: XCTestCase {
    func testEPUBStructureAndKindleCoverMetadata() throws {
        let title = "Weekly Digest: 5-11 December 2026"
        guard let coverJPEG = CoverImageProcessor.generateFallbackCoverJPEG(
            title: title,
            articleCount: 2
        ) else {
            XCTFail("Expected fallback cover JPEG")
            return
        }

        let articles = [
            NewsletterArticle(
                id: "msg-1",
                publication: "Stratechery",
                author: "Ben Thompson",
                title: "AI Hardware Economics",
                date: Date(),
                cleanedXHTMLBody: "<p>Analysis of custom silicon.</p>"
            ),
            NewsletterArticle(
                id: "msg-2",
                publication: "Pragmatic Engineer",
                author: "Gergely Orosz",
                title: "Distributed Systems in 2026",
                date: Date(),
                cleanedXHTMLBody: "<p>Notes on consensus and latency.</p>"
            )
        ]

        let epubData = try EPUBBuilder.build(input: EPUBCompilerInput(
            title: title,
            articles: articles,
            coverJPEG: coverJPEG,
            bookID: "test-book-id"
        ))

        // Verify ZIP local file header starts with uncompressed "mimetype" at byte 0
        XCTAssertGreaterThan(epubData.count, 100)
        let sig = epubData.prefix(4)
        XCTAssertEqual([UInt8](sig), [0x50, 0x4B, 0x03, 0x04])

        // Compression method bytes (offset 8..9) must be 0x00, 0x00 (stored uncompressed)
        XCTAssertEqual(epubData[8], 0x00)
        XCTAssertEqual(epubData[9], 0x00)

        // Filename length at offset 26..27 == 8 ("mimetype")
        XCTAssertEqual(epubData[26], 8)
        XCTAssertEqual(epubData[27], 0)
        let firstName = String(data: epubData.subdata(in: 30..<38), encoding: .utf8)
        XCTAssertEqual(firstName, "mimetype")
        let firstPayload = String(data: epubData.subdata(in: 38..<58), encoding: .utf8)
        XCTAssertEqual(firstPayload, "application/epub+zip")

        // Unzip using /usr/bin/unzip to inspect generated OPF, nav.xhtml, toc.ncx, and cover.jpg
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let epubURL = tempDir.appendingPathComponent("digest.epub")
        try epubData.write(to: epubURL)

        let unzipDir = tempDir.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: unzipDir, withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-q", epubURL.path, "-d", unzipDir.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)

        let opf = try String(contentsOf: unzipDir.appendingPathComponent("OEBPS/content.opf"), encoding: .utf8)
        XCTAssertTrue(opf.contains(#"<meta name="cover" content="cover-image"/>"#))
        XCTAssertTrue(opf.contains(#"properties="cover-image""#))
        XCTAssertTrue(opf.contains("<dc:title>Weekly Digest: 5-11 December 2026</dc:title>"))

        let nav = try String(contentsOf: unzipDir.appendingPathComponent("OEBPS/nav.xhtml"), encoding: .utf8)
        XCTAssertTrue(nav.contains("Stratechery"))
        XCTAssertTrue(nav.contains("Pragmatic Engineer"))
        XCTAssertTrue(nav.contains("AI Hardware Economics"))

        let ncx = try String(contentsOf: unzipDir.appendingPathComponent("OEBPS/toc.ncx"), encoding: .utf8)
        XCTAssertTrue(ncx.contains("Stratechery"))
        XCTAssertTrue(ncx.contains("Distributed Systems in 2026"))

        let coverBytes = try Data(contentsOf: unzipDir.appendingPathComponent("OEBPS/cover.jpg"))
        XCTAssertEqual([UInt8](coverBytes.prefix(2)), [0xFF, 0xD8]) // JPEG SOI marker

        // Also verify PDF export produces valid PDF bytes
        let pdfData = try PDFBuilder.build(input: EPUBCompilerInput(
            title: title,
            articles: articles,
            coverJPEG: coverJPEG
        ))
        XCTAssertEqual(String(data: pdfData.prefix(5), encoding: .ascii), "%PDF-")
    }

    func testEPUBBundlesInlineImagesAndRewritesSrc() throws {
        guard let coverJPEG = CoverImageProcessor.generateFallbackCoverJPEG(
            title: "Image Test",
            articleCount: 1
        ) else {
            XCTFail("Expected fallback cover JPEG")
            return
        }

        let dataURI = "data:image/jpeg;base64,\(coverJPEG.base64EncodedString())"
        let article = NewsletterArticle(
            id: "img-msg-1",
            publication: "Design Notes",
            author: "Alex",
            title: "Visual Essay",
            date: Date(),
            cleanedXHTMLBody: "<p>Hello</p><img src=\"\(dataURI)\" alt=\"Chart\"/>"
        )

        let epubData = try EPUBBuilder.build(input: EPUBCompilerInput(
            title: "Image Test",
            articles: [article],
            coverJPEG: coverJPEG,
            bookID: "img-book-id"
        ))

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let epubURL = tempDir.appendingPathComponent("images.epub")
        try epubData.write(to: epubURL)
        let unzipDir = tempDir.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: unzipDir, withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-q", epubURL.path, "-d", unzipDir.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)

        let opf = try String(contentsOf: unzipDir.appendingPathComponent("OEBPS/content.opf"), encoding: .utf8)
        XCTAssertTrue(opf.contains("images/img-001.jpg"))

        let articleHTML = try String(contentsOf: unzipDir.appendingPathComponent("OEBPS/articles/article-001.xhtml"), encoding: .utf8)
        XCTAssertTrue(articleHTML.contains("../images/img-001.jpg"))
        XCTAssertFalse(articleHTML.contains("data:image/jpeg;base64"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unzipDir.appendingPathComponent("OEBPS/images/img-001.jpg").path))
    }
}
