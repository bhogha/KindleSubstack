import Foundation

public enum DigestFormat: String, Codable, CaseIterable, Sendable {
    case epub = "EPUB 3"
    case pdf = "PDF (Scribe Notes)"

    public var fileExtension: String {
        switch self {
        case .epub: return "epub"
        case .pdf: return "pdf"
        }
    }

    public var mimeType: String {
        switch self {
        case .epub: return "application/epub+zip"
        case .pdf: return "application/pdf"
        }
    }
}

public enum NewsletterPlatform: String, Codable, CaseIterable, Sendable {
    case substack = "Substack"
    case beehiiv = "beehiiv"
    case kit = "Kit"
    case ghost = "Ghost"
    case mailerLite = "MailerLite"
    case flodesk = "Flodesk"
    case buttondown = "Buttondown"
    case getResponse = "GetResponse"
    case other = "Newsletter"
}

public struct NewsletterArticle: Identifiable, Codable, Hashable, Sendable {
    public let id: String               // Gmail message ID
    public let threadId: String
    public let platform: NewsletterPlatform
    public let publication: String      // e.g. "Stratechery"
    public let author: String
    public let title: String
    public let subtitle: String?
    public let date: Date
    public let rawHTML: String
    public let rawPlain: String
    public let cleanedXHTMLBody: String
    public let plainTextSummary: String
    public let webURL: URL?
    public let isPromotional: Bool
    public let promotionReason: String?
    public var isIncluded: Bool

    public init(
        id: String,
        threadId: String = "",
        platform: NewsletterPlatform = .substack,
        publication: String,
        author: String = "",
        title: String,
        subtitle: String? = nil,
        date: Date,
        rawHTML: String = "",
        rawPlain: String = "",
        cleanedXHTMLBody: String,
        plainTextSummary: String = "",
        webURL: URL? = nil,
        isPromotional: Bool = false,
        promotionReason: String? = nil,
        isIncluded: Bool = true
    ) {
        self.id = id
        self.threadId = threadId
        self.platform = platform
        self.publication = publication
        self.author = author
        self.title = title
        self.subtitle = subtitle
        self.date = date
        self.rawHTML = rawHTML
        self.rawPlain = rawPlain
        self.cleanedXHTMLBody = cleanedXHTMLBody
        self.plainTextSummary = plainTextSummary
        self.webURL = webURL
        self.isPromotional = isPromotional
        self.promotionReason = promotionReason
        self.isIncluded = isIncluded
    }
}

public struct CoverBackdrop: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let author: String?
    public let imageURL: URL
    public let thumbnailURL: URL?
    public let width: Int?
    public let height: Int?
    public let device: String?

    public init(
        id: String,
        title: String,
        author: String? = nil,
        imageURL: URL,
        thumbnailURL: URL? = nil,
        width: Int? = nil,
        height: Int? = nil,
        device: String? = nil
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.imageURL = imageURL
        self.thumbnailURL = thumbnailURL
        self.width = width
        self.height = height
        self.device = device
    }
}

public enum DeliveryStatus: String, Codable, Sendable {
    case sent = "Sent"
    case failed = "Failed"
    case exportedLocally = "Exported Locally"
    case skippedDuplicate = "Skipped (Duplicate)"
}

public struct DigestHistoryEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let digestTitle: String
    public let weekKey: String
    public let format: DigestFormat
    public let articleCount: Int
    public let fileSizeBytes: Int64
    public let status: DeliveryStatus
    public let sentMessageIDs: [String]
    public let recipientEmail: String
    public let coverTitle: String?
    public let errorMessage: String?
    public let localFilePath: String?

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        digestTitle: String,
        weekKey: String,
        format: DigestFormat,
        articleCount: Int,
        fileSizeBytes: Int64,
        status: DeliveryStatus,
        sentMessageIDs: [String],
        recipientEmail: String,
        coverTitle: String? = nil,
        errorMessage: String? = nil,
        localFilePath: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.digestTitle = digestTitle
        self.weekKey = weekKey
        self.format = format
        self.articleCount = articleCount
        self.fileSizeBytes = fileSizeBytes
        self.status = status
        self.sentMessageIDs = sentMessageIDs
        self.recipientEmail = recipientEmail
        self.coverTitle = coverTitle
        self.errorMessage = errorMessage
        self.localFilePath = localFilePath
    }
}

public enum WeekRangeFormatter {
    /// Formats a 7-day digest title like `"Weekly Digest: 5-11 December 2026"`.
    public static func digestTitle(
        endingOn endDate: Date = Date(),
        daysBack: Int = 6,
        calendar: Calendar = .current,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) -> String {
        let endDay = calendar.startOfDay(for: endDate)
        let startDay = calendar.date(byAdding: .day, value: -daysBack, to: endDay) ?? endDay

        let startComps = calendar.dateComponents([.day, .month, .year], from: startDay)
        let endComps = calendar.dateComponents([.day, .month, .year], from: endDay)

        let monthFormatter = DateFormatter()
        monthFormatter.calendar = calendar
        monthFormatter.locale = locale
        monthFormatter.dateFormat = "MMMM"

        guard let sDay = startComps.day,
              let sMonth = startComps.month,
              let sYear = startComps.year,
              let eDay = endComps.day,
              let eMonth = endComps.month,
              let eYear = endComps.year else {
            return "Weekly Digest"
        }

        let endMonthName = monthFormatter.string(from: endDay)
        if sYear == eYear && sMonth == eMonth {
            return "Weekly Digest: \(sDay)-\(eDay) \(endMonthName) \(eYear)"
        } else if sYear == eYear {
            let startMonthName = monthFormatter.string(from: startDay)
            return "Weekly Digest: \(sDay) \(startMonthName)-\(eDay) \(endMonthName) \(eYear)"
        } else {
            let startMonthName = monthFormatter.string(from: startDay)
            return "Weekly Digest: \(sDay) \(startMonthName) \(sYear)-\(eDay) \(endMonthName) \(eYear)"
        }
    }

    public static func weekKey(
        for date: Date = Date(),
        calendar: Calendar = Calendar(identifier: .iso8601)
    ) -> String {
        let year = calendar.component(.yearForWeekOfYear, from: date)
        let week = calendar.component(.weekOfYear, from: date)
        return String(format: "%04d-W%02d", year, week)
    }

    public static func fileName(for title: String, format: DigestFormat) -> String {
        "\(title).\(format.fileExtension)"
    }
}
