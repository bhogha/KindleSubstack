import AppKit
import CoreGraphics
import CoreText
import Foundation

public enum CoverImageProcessor {
    /// Kindle Scribe native aspect ratio is 3:4 (1860 x 2480).
    public static let scribeSize = CGSize(width: 1860, height: 2480)

    /// Converts and resizes raw image data (PNG/JPEG/WebP) into a Kindle Scribe-ready JPEG.
    public static func convertToScribeJPEG(
        imageData: Data,
        targetSize: CGSize = scribeSize,
        compressionQuality: CGFloat = 0.85
    ) -> Data? {
        guard let nsImage = NSImage(data: imageData),
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }

        let targetW = Int(targetSize.width)
        let targetH = Int(targetSize.height)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: targetW,
                  height: targetH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else {
            return nil
        }

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: targetW, height: targetH))

        let srcW = CGFloat(cgImage.width)
        let srcH = CGFloat(cgImage.height)
        let scale = max(targetSize.width / srcW, targetSize.height / srcH)
        let drawW = srcW * scale
        let drawH = srcH * scale
        let drawX = (targetSize.width - drawW) / 2.0
        let drawY = (targetSize.height - drawH) / 2.0

        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: drawX, y: drawY, width: drawW, height: drawH))

        guard let outImage = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: outImage)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: compressionQuality])
    }

    /// Generates a clean, high-contrast e-ink fallback cover JPEG if ReaderBackdrop is unavailable.
    public static func generateFallbackCoverJPEG(
        title: String,
        subtitle: String = "Substack Weekly Digest",
        articleCount: Int,
        targetSize: CGSize = scribeSize
    ) -> Data? {
        let width = Int(targetSize.width)
        let height = Int(targetSize.height)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else {
            return nil
        }

        // Crisp white e-ink background
        ctx.setFillColor(CGColor(red: 0.98, green: 0.98, blue: 0.97, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Minimalist double border
        ctx.setStrokeColor(CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1))
        ctx.setLineWidth(8)
        ctx.stroke(CGRect(x: 90, y: 90, width: width - 180, height: height - 180))
        ctx.setLineWidth(2)
        ctx.stroke(CGRect(x: 112, y: 112, width: width - 224, height: height - 224))

        // Draw typography using NSGraphicsContext
        let graphicsContext = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphicsContext

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = 14

        let kickerAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont(name: "Georgia", size: 42) ?? NSFont.systemFont(ofSize: 42),
            .foregroundColor: NSColor(white: 0.35, alpha: 1),
            .paragraphStyle: paragraph
        ]
        NSAttributedString(string: subtitle.uppercased(), attributes: kickerAttrs)
            .draw(in: CGRect(x: 180, y: CGFloat(height) * 0.66, width: CGFloat(width) - 360, height: 100))

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont(name: "Georgia-Bold", size: 96) ?? NSFont.boldSystemFont(ofSize: 96),
            .foregroundColor: NSColor.black,
            .paragraphStyle: paragraph
        ]
        NSAttributedString(string: title, attributes: titleAttrs)
            .draw(in: CGRect(x: 180, y: CGFloat(height) * 0.38, width: CGFloat(width) - 360, height: 500))

        let footerAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont(name: "Georgia-Italic", size: 40) ?? NSFont.systemFont(ofSize: 40),
            .foregroundColor: NSColor(white: 0.3, alpha: 1),
            .paragraphStyle: paragraph
        ]
        let countLabel = "\(articleCount) \(articleCount == 1 ? "Article" : "Articles") • Kindle Scribe Edition"
        NSAttributedString(string: countLabel, attributes: footerAttrs)
            .draw(in: CGRect(x: 180, y: 220, width: CGFloat(width) - 360, height: 100))

        NSGraphicsContext.restoreGraphicsState()

        guard let outImage = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: outImage)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    }
}
