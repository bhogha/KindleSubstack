import Foundation

public struct CleanedArticleHTML: Equatable, Sendable {
    public let xhtmlBody: String
    public let plainText: String
    public let extractedWebURL: URL?

    public init(xhtmlBody: String, plainText: String, extractedWebURL: URL?) {
        self.xhtmlBody = xhtmlBody
        self.plainText = plainText
        self.extractedWebURL = extractedWebURL
    }
}

public enum HTMLCleaner {
    /// Cleans a Substack HTML (or plain text) email body into EPUB-safe XHTML.
    public static func clean(html: String, plainTextFallback: String = "") -> CleanedArticleHTML {
        let trimmedHTML = html.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedHTML.isEmpty {
            let xhtml = plainTextToXHTML(plainTextFallback)
            return CleanedArticleHTML(xhtmlBody: xhtml, plainText: plainTextFallback, extractedWebURL: nil)
        }

        var working = trimmedHTML
        let webURL = extractSubstackPostURL(from: working)

        // 1. Extract <body> content if present
        if let bodyRange = working.range(of: #"(?is)<body[^>]*>([\s\S]*?)</body>"#, options: .regularExpression) {
            let bodySlice = String(working[bodyRange])
            working = bodySlice
                .replacingOccurrences(of: #"(?is)^<body[^>]*>"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"(?is)</body>$"#, with: "", options: .regularExpression)
        }

        // 2. Remove head, style, script, noscript, comments
        working = removeMatches(of: #"(?is)<!--[\s\S]*?-->"#, in: working)
        working = removeMatches(of: #"(?is)<(head|style|script|noscript|title|xml|o:p)\b[^>]*>[\s\S]*?</\1>"#, in: working)
        working = removeMatches(of: #"(?is)<(meta|link|base)\b[^>]*\/?>"#, in: working)

        // 3. Remove hidden preheaders (display:none, mso-hide:all, visibility:hidden)
        working = removeMatches(
            of: #"(?is)<(div|span|p|td|tr)\b[^>]*style\s*=\s*["'][^"']*(display\s*:\s*none|mso-hide\s*:\s*all|visibility\s*:\s*hidden)[^"']*["'][^>]*>[\s\S]*?</\1>"#,
            in: working
        )

        // 4. Remove 1x1 tracking pixels and Substack open trackers
        working = removeTrackingImages(in: working)

        // 5. Remove Substack header & footer boilerplate blocks
        working = stripSubstackChrome(in: working)

        // 6. Unwrap Substack redirect/tracking URLs in <a href="...">
        working = unwrapAnchorURLs(in: working)

        // 7. Convert layout tables and excess divs/spans into clean semantic XHTML
        working = normalizeStructureToXHTML(working)

        let plain = stripTagsToPlainText(working)
        return CleanedArticleHTML(
            xhtmlBody: working,
            plainText: plain.isEmpty ? plainTextFallback : plain,
            extractedWebURL: webURL
        )
    }

    /// Unwraps Substack redirect URLs (e.g. `https://substack.com/redirect/...`) and strips tracking query params.
    public static func unwrapSubstackURL(_ rawURLString: String) -> String {
        let decodedEntities = rawURLString
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let url = URL(string: decodedEntities) else {
            return decodedEntities
        }

        let host = url.host?.lowercased() ?? ""

        // Handle https://substack.com/redirect/<base64url-json-or-payload>
        if host.contains("substack.com"), url.path.hasPrefix("/redirect/") {
            if let unwrapped = decodeSubstackRedirect(url: url) {
                return stripTrackingQueryParams(from: unwrapped)
            }
        }

        // Handle generic ?u=... or ?url=... redirect wrappers
        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let items = components.queryItems {
            for key in ["u", "url", "redirect", "target"] {
                if let val = items.first(where: { $0.name == key })?.value,
                   val.hasPrefix("http://") || val.hasPrefix("https://") {
                    return stripTrackingQueryParams(from: val)
                }
            }
        }

        return stripTrackingQueryParams(from: decodedEntities)
    }

    private static func decodeSubstackRedirect(url: URL) -> String? {
        let pathParts = url.pathComponents.filter { $0 != "/" && $0 != "redirect" }
        // Substack redirect format: /redirect/2/<base64url-json> or /redirect/<base64url-json>
        for part in pathParts.reversed() {
            // Strip any signature suffix if separated by '.'
            let candidate = part.split(separator: ".").first.map(String.init) ?? part
            if let data = Data(base64URLEncoded: candidate) {
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    for key in ["e", "u", "url", "target"] {
                        if let target = json[key] as? String,
                           target.hasPrefix("http://") || target.hasPrefix("https://") {
                            return target
                        }
                    }
                }
                if let rawStr = String(data: data, encoding: .utf8),
                   rawStr.hasPrefix("http://") || rawStr.hasPrefix("https://") {
                    return rawStr
                }
            }
        }
        return nil
    }

    private static func stripTrackingQueryParams(from urlString: String) -> String {
        guard var components = URLComponents(string: urlString) else { return urlString }
        let trackingKeys: Set<String> = [
            "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content",
            "r", "token", "publication_id", "post_id", "isFreemail", "triedRedirect",
            "action", "fbclid", "gclid", "mc_cid", "mc_eid",
            "_bhlid", "ck_subscriber_id", "ml_subscriber", "ml_subscriber_hash"
        ]
        if let items = components.queryItems {
            let filtered = items.filter { !trackingKeys.contains($0.name) }
            components.queryItems = filtered.isEmpty ? nil : filtered
        }
        return components.url?.absoluteString ?? urlString
    }

    private static func extractSubstackPostURL(from html: String) -> URL? {
        let pattern = #"https?://[a-zA-Z0-9.-]+\.substack\.com/p/[a-zA-Z0-9-]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range, in: html) else {
            return nil
        }
        return URL(string: String(html[range]))
    }

    private static func removeTrackingImages(in html: String) -> String {
        var result = html
        // Remove images from known tracking endpoints across Substack, beehiiv, Kit, MailerLite, Flodesk, Buttondown, GetResponse
        result = removeMatches(
            of: #"(?is)<img\b[^>]*src\s*=\s*["'][^"']*(open\.substack\.com|email\.mg\d*\.substack\.com/o/|beehiiv\.com/t/|click\.convertkit-mail\d*\.com/o/|track\.mailerlite\.com|mlsend\.com/o/|flodesk\.com/t/|buttondown\.email/open/|getresponse\.com/open\.html|/track/|pixel\.gif|spacer\.gif)[^"']*["'][^>]*\/?>"#,
            in: result
        )
        // Remove 1x1 or 0x0 images
        result = removeMatches(
            of: #"(?is)<img\b[^>]*(width\s*=\s*["']?[01]["']?[^>]*height\s*=\s*["']?[01]["']?|height\s*=\s*["']?[01]["']?[^>]*width\s*=\s*["']?[01]["']?)[^>]*\/?>"#,
            in: result
        )
        return result
    }

    private static func stripSubstackChrome(in html: String) -> String {
        var result = html

        // Remove common newsletter header/footer links & blocks
        let chromeLinePatterns = [
            #"(?is)<(p|div|td|tr|span)\b[^>]*>[^<]{0,120}(View in browser|Read in browser|Read online|Open in app|Read in app|Forwarded this email\?|Bu e-postay(?:&#305;|ı)\s*m(?:&#305;|ı)\s*ilettiniz\?|Subscribe here for more|Start writing|Get the Substack app|Unsubscribe|Manage subscription|Manage preferences|Update your preferences|Powered by beehiiv|Sent with ConvertKit|Built with Kit|Sent via MailerLite|Made with Flodesk|Powered by Ghost|Sent with Buttondown|Powered by GetResponse)[\s\S]{0,400}?</\1>"#,
            #"(?is)<a\b[^>]*>[^<]*(Unsubscribe|Manage subscription|Manage preferences|Update your preferences|View in browser|Read in browser|Read online|Open in app|Read in app|Subscribe here)[^<]*</a>"#,
            #"(?is)<(p|div|td)\b[^>]*class\s*=\s*["'][^"']*(footer|unsubscribe|email-footer|post-footer|subscription-widget)[^"']*["'][^>]*>[\s\S]*?</\1>"#
        ]

        for pattern in chromeLinePatterns {
            result = removeMatches(of: pattern, in: result)
        }

        // Remove trailing Substack copyright / "You received this email because" footer if present
        if let footerRange = result.range(
            of: #"(?is)<(p|div|table)\b[^>]*>[\s\S]{0,200}?(You received this email because|©\s*20\d\d\s+Substack|Substack,\s*Inc\.|548 Market Street)[\s\S]*$"#,
            options: .regularExpression
        ) {
            // Only trim if it's in the last 25% of the document so we never accidentally cut article content
            let offset = result.distance(from: result.startIndex, to: footerRange.lowerBound)
            if offset > (result.count * 3) / 4 {
                result.removeSubrange(footerRange)
            }
        }

        return result
    }

    private static func unwrapAnchorURLs(in html: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: #"(?is)<a\b([^>]*?)href\s*=\s*(["'])(.*?)\2([^>]*)>"#
        ) else {
            return html
        }

        var result = html
        let matches = regex.matches(in: result, range: NSRange(result.startIndex..., in: result))
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: result),
                  let preRange = Range(match.range(at: 1), in: result),
                  let urlRange = Range(match.range(at: 3), in: result),
                  let postRange = Range(match.range(at: 4), in: result) else {
                continue
            }
            let rawURL = String(result[urlRange])
            let cleanURL = unwrapSubstackURL(rawURL)
            let escapedURL = escapeXMLAttribute(cleanURL)
            let pre = String(result[preRange])
            let post = String(result[postRange])
            let replacement = "<a\(pre)href=\"\(escapedURL)\"\(post)>"
            result.replaceSubrange(fullRange, with: replacement)
        }
        return result
    }

    private static func normalizeStructureToXHTML(_ html: String) -> String {
        var result = html

        // Strip inline style, class, id, align, bgcolor, width, height (except on img), data-* attributes
        // Keep href on <a>, src and alt on <img>
        result = removeMatches(of: #"(?is)\s+(style|class|id|bgcolor|align|valign|cellpadding|cellspacing|border|role|aria-[a-z-]+|data-[a-z0-9-]+)\s*=\s*(["'])[\s\S]*?\2"#, in: result)

        // Unwrap layout tables (table, tbody, thead, tr, td, th) into clean blocks
        result = result.replacingOccurrences(of: #"(?is)</?(table|tbody|thead|tfoot|tr|th|center|font)\b[^>]*>"#, with: "\n", options: .regularExpression)
        result = result.replacingOccurrences(of: #"(?is)<td\b[^>]*>"#, with: "<div>", options: .regularExpression)
        result = result.replacingOccurrences(of: #"(?is)</td>"#, with: "</div>", options: .regularExpression)

        // Self-close void HTML tags for strict XHTML compatibility
        result = result.replacingOccurrences(of: #"(?is)<br\b[^>]*\/?>"#, with: "<br/>", options: .regularExpression)
        result = result.replacingOccurrences(of: #"(?is)<hr\b[^>]*\/?>"#, with: "<hr/>", options: .regularExpression)
        result = selfCloseImgTags(in: result)

        // Replace HTML &nbsp; with regular spaces for valid XHTML
        result = result.replacingOccurrences(of: "&nbsp;", with: " ")

        // Escape bare ampersands not already part of an XML entity
        result = result.replacingOccurrences(
            of: #"&(?!(?:amp|lt|gt|quot|apos|#\d+|#x[0-9a-fA-F]+);)"#,
            with: "&amp;",
            options: .regularExpression
        )

        // Collapse excessive empty divs/paragraphs/whitespace
        result = removeMatches(of: #"(?is)<(p|div|span)\b[^>]*>\s*</\1>"#, in: result)
        result = result.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)

        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func selfCloseImgTags(in html: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"(?is)<img\b([^>]*?)(/?)>"#) else {
            return html
        }
        var result = html
        let matches = regex.matches(in: result, range: NSRange(result.startIndex..., in: result))
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: result),
                  let attrsRange = Range(match.range(at: 1), in: result) else {
                continue
            }
            let attrs = String(result[attrsRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            let replacement = attrs.isEmpty ? "<img/>" : "<img \(attrs)/>"
            result.replaceSubrange(fullRange, with: replacement)
        }
        return result
    }

    public static func plainTextToXHTML(_ text: String) -> String {
        let paragraphs = text
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return paragraphs.map { para in
            let escaped = escapeXMLText(para).replacingOccurrences(of: "\n", with: "<br/>")
            return "<p>\(escaped)</p>"
        }.joined(separator: "\n")
    }

    public static func stripTagsToPlainText(_ html: String) -> String {
        var text = html
        text = text.replacingOccurrences(of: #"(?is)<(br|p|div|h[1-6]|li|blockquote|hr)\b[^>]*\/?>"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?is)<[^>]+>"#, with: "", options: .regularExpression)
        // Decode named and numeric HTML entities
        text = decodeHTMLEntities(text)
        text = text.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeHTMLEntities(_ input: String) -> String {
        var result = input
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")

        guard let regex = try? NSRegularExpression(pattern: #"&#(x[0-9a-fA-F]+|\d+);"#) else {
            return result
        }
        let matches = regex.matches(in: result, range: NSRange(result.startIndex..., in: result))
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: result),
                  let codeRange = Range(match.range(at: 1), in: result) else {
                continue
            }
            let codeStr = String(result[codeRange])
            let scalarValue: UInt32? = codeStr.hasPrefix("x") || codeStr.hasPrefix("X")
                ? UInt32(codeStr.dropFirst(), radix: 16)
                : UInt32(codeStr, radix: 10)
            if let scalarValue, let scalar = UnicodeScalar(scalarValue) {
                result.replaceSubrange(fullRange, with: String(scalar))
            }
        }
        return result
    }

    public static func escapeXMLText(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    public static func escapeXMLAttribute(_ text: String) -> String {
        escapeXMLText(text)
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func removeMatches(of pattern: String, in input: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        let range = NSRange(input.startIndex..., in: input)
        return regex.stringByReplacingMatches(in: input, range: range, withTemplate: "")
    }
}
