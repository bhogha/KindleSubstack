import AppKit
import CoreGraphics
import CoreText
import Foundation

public enum PDFBuilder {
    /// Kindle Scribe 3:4 aspect ratio in points (612 x 816 pt).
    private static let pageRect = CGRect(x: 0, y: 0, width: 612, height: 816)

    public static func build(input: EPUBCompilerInput) throws -> Data {
        guard !input.articles.isEmpty else {
            throw EPUBBuilderError.noArticles
        }

        let pdfData = NSMutableData()
        var mediaBox = pageRect
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw EPUBBuilderError.noArticles
        }

        // 1. Cover page
        ctx.beginPDFPage(nil)
        if let nsImage = NSImage(data: input.coverJPEG),
           let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            ctx.draw(cgImage, in: pageRect)
        }
        ctx.endPDFPage()

        // 2. Table of Contents + Articles with Scribe margin-note column
        let attributedBody = buildAttributedDigest(title: input.title, articles: input.articles)
        let framesetter = CTFramesetterCreateWithAttributedString(attributedBody as CFAttributedString)

        // Leave generous right-hand margin (170 pt) for handwritten Scribe notes
        let textRect = CGRect(x: 42, y: 48, width: pageRect.width - 42 - 176, height: pageRect.height - 96)
        var currentRange = CFRange(location: 0, length: 0)
        var pageNumber = 2

        while currentRange.location < attributedBody.length {
            ctx.beginPDFPage(nil)

            // Draw subtle vertical divider & "NOTES" header in the right margin
            drawScribeMarginGuide(in: ctx, pageNumber: pageNumber)

            let path = CGPath(rect: textRect, transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, currentRange, path, nil)
            CTFrameDraw(frame, ctx)

            let visibleRange = CTFrameGetVisibleStringRange(frame)
            if visibleRange.length <= 0 { break }
            currentRange.location += visibleRange.length
            pageNumber += 1

            ctx.endPDFPage()
        }

        ctx.closePDF()
        return pdfData as Data
    }

    private static func drawScribeMarginGuide(in ctx: CGContext, pageNumber: Int) {
        let dividerX = pageRect.width - 156
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(red: 0.82, green: 0.82, blue: 0.82, alpha: 1))
        ctx.setLineWidth(0.75)
        ctx.move(to: CGPoint(x: dividerX, y: 48))
        ctx.addLine(to: CGPoint(x: dividerX, y: pageRect.height - 48))
        ctx.strokePath()

        // Subtle horizontal note rules in the margin
        ctx.setStrokeColor(CGColor(red: 0.90, green: 0.90, blue: 0.90, alpha: 1))
        ctx.setLineWidth(0.5)
        var y: CGFloat = 72
        while y < pageRect.height - 72 {
            ctx.move(to: CGPoint(x: dividerX + 10, y: y))
            ctx.addLine(to: CGPoint(x: pageRect.width - 24, y: y))
            y += 24
        }
        ctx.strokePath()

        let gc = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gc
        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont(name: "Georgia", size: 8.5) ?? NSFont.systemFont(ofSize: 8.5),
            .foregroundColor: NSColor(white: 0.5, alpha: 1)
        ]
        NSAttributedString(string: "NOTES  •  p.\(pageNumber)", attributes: labelAttrs)
            .draw(at: CGPoint(x: dividerX + 10, y: pageRect.height - 42))
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    private static func buildAttributedDigest(title: String, articles: [NewsletterArticle]) -> NSAttributedString {
        let output = NSMutableAttributedString()

        let titlePara = NSMutableParagraphStyle()
        titlePara.paragraphSpacing = 10
        let h1Font = NSFont(name: "Georgia-Bold", size: 18) ?? NSFont.boldSystemFont(ofSize: 18)
        let h2Font = NSFont(name: "Georgia-Bold", size: 14) ?? NSFont.boldSystemFont(ofSize: 14)
        let metaFont = NSFont(name: "Georgia-Italic", size: 9.5) ?? NSFont.systemFont(ofSize: 9.5)
        let bodyFont = NSFont(name: "Georgia", size: 10.5) ?? NSFont.systemFont(ofSize: 10.5)

        output.append(NSAttributedString(
            string: "\(title)\n",
            attributes: [.font: h1Font, .foregroundColor: NSColor.black, .paragraphStyle: titlePara]
        ))
        output.append(NSAttributedString(
            string: "Table of Contents\n\n",
            attributes: [.font: metaFont, .foregroundColor: NSColor.darkGray]
        ))

        let grouped = Dictionary(grouping: articles) { $0.publication }
        for pub in grouped.keys.sorted() {
            output.append(NSAttributedString(
                string: "\(pub)\n",
                attributes: [.font: NSFont(name: "Georgia-Bold", size: 10.5) ?? bodyFont, .foregroundColor: NSColor.black]
            ))
            for art in grouped[pub] ?? [] {
                output.append(NSAttributedString(
                    string: "  • \(art.title)\n",
                    attributes: [.font: bodyFont, .foregroundColor: NSColor.black]
                ))
            }
            output.append(NSAttributedString(string: "\n", attributes: [.font: bodyFont]))
        }

        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateStyle = .medium

        let bodyPara = NSMutableParagraphStyle()
        bodyPara.alignment = .justified
        bodyPara.lineSpacing = 4
        bodyPara.paragraphSpacing = 8

        for article in articles {
            output.append(NSAttributedString(
                string: "\n————————————————————\n",
                attributes: [.font: metaFont, .foregroundColor: NSColor.gray]
            ))
            output.append(NSAttributedString(
                string: "\(article.publication.uppercased())\n",
                attributes: [.font: metaFont, .foregroundColor: NSColor.darkGray]
            ))
            output.append(NSAttributedString(
                string: "\(article.title)\n",
                attributes: [.font: h2Font, .foregroundColor: NSColor.black, .paragraphStyle: titlePara]
            ))
            output.append(NSAttributedString(
                string: "\(dateFormatter.string(from: article.date))\n\n",
                attributes: [.font: metaFont, .foregroundColor: NSColor.darkGray]
            ))

            let plainBody = HTMLCleaner.stripTagsToPlainText(article.cleanedXHTMLBody)
            output.append(NSAttributedString(
                string: "\(plainBody)\n\n",
                attributes: [.font: bodyFont, .foregroundColor: NSColor.black, .paragraphStyle: bodyPara]
            ))
        }

        return output
    }
}
