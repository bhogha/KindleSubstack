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
        (#"\blast\s+chance\s+to\s+(?:save|subscribe|upgrade)\b"#, "Urgency promo blast"),
        (#"\bsubscribe\s+now\s+and\s+save\b"#, "Subscription discount blast"),
        (#"\bget\s+\d{1,3}%\s+off\b"#, "Discount offer"),
        (#"\bannual\s+(?:plan|subscription)\s+sale\b"#, "Subscription sale")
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
        "50% off",
        "40% off",
        "30% off",
        "25% off",
        "20% off"
    ]

    /// Evaluates whether an email is purely promotional/sale rather than a genuine newsletter issue.
    public static func evaluate(
        subject: String,
        plainTextBody: String,
        sender: String = ""
    ) -> PromotionCheckResult {
        let lowerSubject = subject.lowercased()
        let lowerBody = plainTextBody.lowercased()
        let lowerSender = sender.lowercased()

        // Substack system/billing/account emails (non-article)
        if lowerSender.contains("no-reply@substack.com") || lowerSender.contains("support@substack.com") {
            if lowerSubject.contains("receipt") || lowerSubject.contains("payment") || lowerSubject.contains("verify") {
                return PromotionCheckResult(isPromotional: true, reason: "Substack account/billing notice")
            }
        }

        // Strong promotional subject match
        for (pattern, label) in strongPromoSubjectPatterns {
            if lowerSubject.range(of: pattern, options: .regularExpression) != nil {
                return PromotionCheckResult(isPromotional: true, reason: label)
            }
        }

        // Short body + multiple promo signals -> pure promo blast
        let wordCount = plainTextBody
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .count

        var softHits = 0
        for phrase in softPromoPhrases {
            if lowerSubject.contains(phrase) || lowerBody.contains(phrase) {
                softHits += 1
            }
        }

        if wordCount < 350 && softHits >= 2 {
            return PromotionCheckResult(isPromotional: true, reason: "Short promotional blast (\(softHits) promo signals)")
        }

        if wordCount < 180 && softHits >= 1 && (lowerSubject.contains("sale") || lowerSubject.contains("deal") || lowerSubject.contains("offer") || lowerSubject.contains("discount")) {
            return PromotionCheckResult(isPromotional: true, reason: "Short discount email")
        }

        return PromotionCheckResult(isPromotional: false, reason: nil)
    }
}
