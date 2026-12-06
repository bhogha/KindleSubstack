import Foundation

public struct PromotionCheckResult: Equatable, Sendable {
    public let isPromotional: Bool
    public let reason: String?

    public init(isPromotional: Bool, reason: String? = nil) {
        self.isPromotional = isPromotional
        self.reason = reason
    }
}

public enum NewsletterFilter {
    private static let strongPromoSubjectPatterns: [(pattern: String, label: String)] = [
        (#"\bblack\s+friday\b"#, "Black Friday promotion"),
        (#"\bcyber\s+monday\b"#, "Cyber Monday promotion"),
        (#"\b\d{1,3}\s*%\s*off\b"#, "Percentage discount offer"),
        (#"\bsave\s+\d{1,3}\s*%"#, "Percentage savings offer"),
        (#"\blimited[\s-]+time\s+offer\b"#, "Limited-time offer"),
        (#"\bspecial\s+offer\b"#, "Special offer"),
        (#"\bpromo(?:tional)?\s+code\b"#, "Promo code blast"),
        (#"\bdiscount\s+(?:code|offer|sale)\b"#, "Discount blast"),
        (#"\bflash\s+sale\b"#, "Flash sale"),
        (#"\bholiday\s+sale\b"#, "Holiday sale"),
        (#"\blast\s+chance\s+to\s+(?:save|subscribe|upgrade|buy|shop)\b"#, "Urgency promo blast"),
        (#"\bsubscribe\s+now\s+and\s+save\b"#, "Subscription discount blast"),
        (#"\bget\s+\d{1,3}%\s+off\b"#, "Discount offer"),
        (#"\bannual\s+(?:plan|subscription)\s+sale\b"#, "Subscription sale"),
        (#"\bfree\s+shipping\b"#, "E-commerce free shipping"),
        (#"\b(?:your\s+cart|abandoned\s+cart|left\s+in\s+your\s+cart)\b"#, "Shopping cart reminder"),
        (#"\b(?:price\s+drop|back\s+in\s+stock|deal\s+of\s+the\s+day)\b"#, "Retail marketing email"),
        (#"\b(?:order\s+confirmed|order\s+confirmation|shipping\s+confirmation|has\s+shipped|your\s+receipt|invoice\s+#)\b"#, "Transactional order/receipt")
    ]

    private static let transactionalSubjectPatterns: [(pattern: String, label: String)] = [
        (#"\b(?:verification\s+code|verify\s+your\s+email|one-time\s+password|otp|2fa)\b"#, "Account verification"),
        (#"\b(?:password\s+reset|reset\s+your\s+password|security\s+alert|new\s+sign-?in)\b"#, "Security/account notice"),
        (#"\b(?:payment\s+received|payment\s+failed|billing\s+statement|subscription\s+receipt)\b"#, "Billing notice")
    ]

    private static let softPromoPhrases: [String] = [
        "upgrade to paid",
        "claim your discount",
        "redeem this offer",
        "offer expires",
        "use code ",
        "for a limited time",
        "gift a subscription",
        "give a gift subscription",
        "shop now",
        "buy now",
        "add to cart",
        "free shipping",
        "view in store",
        "shop the collection",
        "50% off",
        "40% off",
        "30% off",
        "25% off",
        "20% off"
    ]

    /// Identifies the newsletter platform from headers and HTML body.
    public static func detectPlatform(
        sender: String = "",
        headersText: String = "",
        rawHTML: String = ""
    ) -> NewsletterPlatform {
        let combined = "\(sender)\n\(headersText)\n\(rawHTML.prefix(12000))".lowercased()

        if combined.contains("substack.com") { return .substack }
        if combined.contains("beehiiv.com") { return .beehiiv }
        if combined.contains("convertkit") || combined.contains("ck.page") || combined.contains("kit.com") { return .kit }
        if combined.contains("ghost.io") || combined.contains("ghost.org") || combined.contains("x-ghost") { return .ghost }
        if combined.contains("mailerlite") || combined.contains("mlsend.com") { return .mailerLite }
        if combined.contains("flodesk.com") { return .flodesk }
        if combined.contains("buttondown.email") || combined.contains("buttondown.com") { return .buttondown }
        if combined.contains("getresponse.com") { return .getResponse }
        return .other
    }

    /// Evaluates whether an email is marketing/transactional rather than a genuine editorial newsletter.
    public static func evaluate(
        subject: String,
        plainTextBody: String,
        sender: String = "",
        platform: NewsletterPlatform = .other,
        hasListHeaders: Bool = true
    ) -> PromotionCheckResult {
        let lowerSubject = subject.lowercased()
        let lowerBody = plainTextBody.lowercased()
        let lowerSender = sender.lowercased()

        // Platform system/billing/account emails (non-article)
        if lowerSender.contains("no-reply@substack.com") || lowerSender.contains("support@substack.com") || lowerSender.contains("noreply@") {
            if lowerSubject.contains("receipt") || lowerSubject.contains("payment") || lowerSubject.contains("verify") {
                return PromotionCheckResult(isPromotional: true, reason: "Account/billing notice")
            }
        }

        // Transactional notices
        for (pattern, label) in transactionalSubjectPatterns {
            if lowerSubject.range(of: pattern, options: .regularExpression) != nil {
                return PromotionCheckResult(isPromotional: true, reason: label)
            }
        }

        // Strong promotional/marketing subject match
        for (pattern, label) in strongPromoSubjectPatterns {
            if lowerSubject.range(of: pattern, options: .regularExpression) != nil {
                return PromotionCheckResult(isPromotional: true, reason: label)
            }
        }

        let wordCount = plainTextBody
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .count

        var softHits = 0
        for phrase in softPromoPhrases {
            if lowerSubject.contains(phrase) || lowerBody.contains(phrase) {
                softHits += 1
            }
        }

        // Short body + multiple marketing signals -> marketing blast
        if wordCount < 350 && softHits >= 2 {
            return PromotionCheckResult(isPromotional: true, reason: "Marketing blast (\(softHits) promo signals)")
        }

        if wordCount < 180 && softHits >= 1 && (lowerSubject.contains("sale") || lowerSubject.contains("deal") || lowerSubject.contains("offer") || lowerSubject.contains("discount") || lowerSubject.contains("shop")) {
            return PromotionCheckResult(isPromotional: true, reason: "Short marketing email")
        }

        // For non-platform general emails (detected via "View in browser" / "Read online"), require either List headers or >= 150 words
        if platform == .other && !hasListHeaders && wordCount < 150 {
            return PromotionCheckResult(isPromotional: true, reason: "Too short / non-newsletter")
        }

        return PromotionCheckResult(isPromotional: false, reason: nil)
    }
}
