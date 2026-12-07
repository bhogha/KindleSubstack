import AppKit
import Foundation
import ImageIO

public struct BundledEPUBImage: Sendable, Equatable {
    public let id: String
    public let href: String
    public let mediaType: String
    public let data: Data

    public init(id: String, href: String, mediaType: String, data: Data) {
        self.id = id
        self.href = href
        self.mediaType = mediaType
        self.data = data
    }
}

public enum EPUBImageBundler {
    private static let maxImageDimension: CGFloat = 1600
    private static let maxDownloadBytes = 15 * 1024 * 1024

    public static func bundleOffline(articles: [NewsletterArticle]) -> (articles: [NewsletterArticle], images: [BundledEPUBImage]) {
        var cache: [String: BundledEPUBImage] = [:]
        var images: [BundledEPUBImage] = []
        var counter = 1

        let updatedArticles = articles.map { article in
            let updatedBody = rewriteImages(in: article.cleanedXHTMLBody) { rawSrc in
                if let existing = cache[rawSrc] {
                    return "../\(existing.href)"
                }
                guard rawSrc.lowercased().hasPrefix("data:image/"),
                      let (rawData, mimeHint) = decodeDataURI(rawSrc),
                      let normalized = normalizeForKindle(data: rawData, mimeHint: mimeHint) else {
                    return nil
                }
                let item = makeBundledImage(index: counter, normalized: normalized)
                counter += 1
                cache[rawSrc] = item
                images.append(item)
                return "../\(item.href)"
            }
            return article.withCleanedXHTMLBody(updatedBody)
        }

        return (updatedArticles, images)
    }

    public static func bundle(
        articles: [NewsletterArticle],
        fetchRemote: Bool = true,
        session: URLSession = .shared
    ) async -> (articles: [NewsletterArticle], images: [BundledEPUBImage]) {
        // 1. Collect all unique image sources across all articles
        var uniqueSources: [String] = []
        var seen: Set<String> = []
        for article in articles {
            for src in extractImageSources(from: article.cleanedXHTMLBody) {
                if seen.insert(src).inserted {
                    uniqueSources.append(src)
                }
            }
        }

        // 2. Resolve/download & normalize each unique image concurrently
        var resolvedBySrc: [String: NormalizedImage] = [:]
        await withTaskGroup(of: (String, NormalizedImage?).self) { group in
            for src in uniqueSources {
                group.addTask {
                    if src.lowercased().hasPrefix("data:image/") {
                        if let (rawData, mimeHint) = decodeDataURI(src),
                           let norm = normalizeForKindle(data: rawData, mimeHint: mimeHint) {
                            return (src, norm)
                        }
                        return (src, nil)
                    }

                    guard fetchRemote,
                          (src.lowercased().hasPrefix("https://") || src.lowercased().hasPrefix("http://")),
                          let url = URL(string: src) else {
                        return (src, nil)
                    }

                    if let (rawData, mimeHint) = await downloadImage(from: url, session: session),
                       let norm = normalizeForKindle(data: rawData, mimeHint: mimeHint) {
                        return (src, norm)
                    }
                    return (src, nil)
                }
            }

            for await (src, norm) in group {
                if let norm {
                    resolvedBySrc[src] = norm
                }
            }
        }

        // 3. Assign deterministic IDs and rewrite article XHTML
        var bundledBySrc: [String: BundledEPUBImage] = [:]
        var images: [BundledEPUBImage] = []
        var counter = 1

        for src in uniqueSources {
            if let norm = resolvedBySrc[src] {
                let item = makeBundledImage(index: counter, normalized: norm)
                counter += 1
                bundledBySrc[src] = item
                images.append(item)
            }
        }

        let updatedArticles = articles.map { article in
            let updatedBody = rewriteImages(in: article.cleanedXHTMLBody) { rawSrc in
                guard let bundled = bundledBySrc[rawSrc] else { return nil }
                return "../\(bundled.href)"
            }
            return article.withCleanedXHTMLBody(updatedBody)
        }

        return (updatedArticles, images)
    }

    // MARK: - Helpers

    private struct NormalizedImage {
        let data: Data
        let mediaType: String
        let fileExtension: String
    }

    private static func makeBundledImage(index: Int, normalized: NormalizedImage) -> BundledEPUBImage {
        let id = String(format: "img-%03d", index)
        let href = String(format: "images/img-%03d.%@", index, normalized.fileExtension)
        return BundledEPUBImage(id: id, href: href, mediaType: normalized.mediaType, data: normalized.data)
    }

    private static func extractImageSources(from xhtml: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"(?is)<img\b[^>]*?src\s*=\s*(["'])(.*?)\1"#) else {
            return []
        }
        let matches = regex.matches(in: xhtml, range: NSRange(xhtml.startIndex..., in: xhtml))
        return matches.compactMap { match in
            guard let range = Range(match.range(at: 2), in: xhtml) else { return nil }
            let raw = String(xhtml[range])
                .replacingOccurrences(of: "&amp;", with: "&")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.isEmpty ? nil : raw
        }
    }

    private static func rewriteImages(in xhtml: String, resolver: (String) -> String?) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: #"(?is)<img\b([^>]*?)src\s*=\s*(["'])(.*?)\2([^>]*?)>"#
        ) else {
            return xhtml
        }

        var result = xhtml
        let matches = regex.matches(in: result, range: NSRange(result.startIndex..., in: result))
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: result),
                  let preRange = Range(match.range(at: 1), in: result),
                  let srcRange = Range(match.range(at: 3), in: result),
                  let postRange = Range(match.range(at: 4), in: result) else {
                continue
            }

            let rawSrc = String(result[srcRange])
                .replacingOccurrences(of: "&amp;", with: "&")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard let newSrc = resolver(rawSrc) else { continue }
            let pre = String(result[preRange])
            let post = String(result[postRange])
            let escaped = HTMLCleaner.escapeXMLAttribute(newSrc)
            let replacement = "<img\(pre)src=\"\(escaped)\"\(post)>"
            result.replaceSubrange(fullRange, with: replacement)
        }
        return result
    }

    private static func downloadImage(from url: URL, session: URLSession) async -> (Data, String?)? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("image/jpeg,image/png,image/gif,image/webp,image/*;q=0.8", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  !data.isEmpty,
                  data.count <= maxDownloadBytes else {
                return nil
            }
            let mime = http.value(forHTTPHeaderField: "Content-Type")?
                .split(separator: ";")
                .first
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            return (data, mime)
        } catch {
            return nil
        }
    }

    private static func decodeDataURI(_ uri: String) -> (Data, String?)? {
        guard let commaIndex = uri.firstIndex(of: ",") else { return nil }
        let header = String(uri[..<commaIndex]).lowercased()
        let payload = String(uri[uri.index(after: commaIndex)...])
        guard header.contains(";base64"),
              let data = Data(base64Encoded: payload, options: .ignoreUnknownCharacters),
              !data.isEmpty else {
            return nil
        }
        let mime = header
            .replacingOccurrences(of: "data:", with: "")
            .split(separator: ";")
            .first
            .map(String.init)
        return (data, mime)
    }

    private static func normalizeForKindle(data: Data, mimeHint: String?) -> NormalizedImage? {
        // Check SVG
        if mimeHint == "image/svg+xml" || isSVG(data) {
            return NormalizedImage(data: data, mediaType: "image/svg+xml", fileExtension: "svg")
        }

        // Check GIF
        if mimeHint == "image/gif" || isGIF(data) {
            return NormalizedImage(data: data, mediaType: "image/gif", fileExtension: "gif")
        }

        // Decode with CGImageSource / NSBitmapImageRep to validate & inspect dimensions
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        guard width > 1, height > 1 else { return nil }

        let detectedType = (CGImageSourceGetType(source) as String?)?.lowercased() ?? ""
        let isNativeJPEG = detectedType.contains("jpeg") || mimeHint == "image/jpeg"
        let isNativePNG = detectedType.contains("png") || mimeHint == "image/png"

        if (isNativeJPEG || isNativePNG) && width <= maxImageDimension && height <= maxImageDimension {
            if isNativeJPEG {
                return NormalizedImage(data: data, mediaType: "image/jpeg", fileExtension: "jpg")
            } else {
                return NormalizedImage(data: data, mediaType: "image/png", fileExtension: "png")
            }
        }

        // Resize / transcode (e.g., WebP, HEIC, AVIF, or oversized JPEG/PNG)
        let scale = min(1.0, maxImageDimension / max(width, height))
        let targetW = max(1, Int((width * scale).rounded()))
        let targetH = max(1, Int((height * scale).rounded()))

        let hasAlpha = cgImage.alphaInfo != .none && cgImage.alphaInfo != .noneSkipLast && cgImage.alphaInfo != .noneSkipFirst

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: targetW,
            pixelsHigh: targetH,
            bitsPerSample: 8,
            samplesPerPixel: hasAlpha ? 4 : 3,
            hasAlpha: hasAlpha,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
        nsImage.draw(
            in: NSRect(x: 0, y: 0, width: targetW, height: targetH),
            from: NSRect(x: 0, y: 0, width: width, height: height),
            operation: .copy,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()

        if hasAlpha, let pngData = rep.representation(using: .png, properties: [:]) {
            return NormalizedImage(data: pngData, mediaType: "image/png", fileExtension: "png")
        }
        if let jpegData = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) {
            return NormalizedImage(data: jpegData, mediaType: "image/jpeg", fileExtension: "jpg")
        }
        return nil
    }

    private static func isGIF(_ data: Data) -> Bool {
        guard data.count >= 6, let header = String(data: data.prefix(6), encoding: .ascii) else {
            return false
        }
        return header == "GIF87a" || header == "GIF89a"
    }

    private static func isSVG(_ data: Data) -> Bool {
        guard let prefix = String(data: data.prefix(256), encoding: .utf8)?.lowercased() else {
            return false
        }
        return prefix.contains("<svg")
    }
}

private extension NewsletterArticle {
    func withCleanedXHTMLBody(_ newBody: String) -> NewsletterArticle {
        NewsletterArticle(
            id: id,
            threadId: threadId,
            platform: platform,
            publication: publication,
            author: author,
            title: title,
            subtitle: subtitle,
            date: date,
            rawHTML: rawHTML,
            rawPlain: rawPlain,
            cleanedXHTMLBody: newBody,
            plainTextSummary: plainTextSummary,
            webURL: webURL,
            isPromotional: isPromotional,
            promotionReason: promotionReason,
            isIncluded: isIncluded
        )
    }
}
