import Foundation

public struct ScheduleConfig: Codable, Equatable, Sendable {
    /// 1 = Sunday, 2 = Monday, ..., 6 = Friday, 7 = Saturday (Foundation Calendar weekday).
    /// Note: launchd StartCalendarInterval uses 0/7 = Sunday, 1 = Monday, ..., 5 = Friday, 6 = Saturday.
    public var calendarWeekday: Int
    public var hour: Int
    public var minute: Int
    public var isEnabled: Bool

    public init(
        calendarWeekday: Int = 6, // Friday
        hour: Int = 15,           // 15:00
        minute: Int = 0,
        isEnabled: Bool = true
    ) {
        self.calendarWeekday = calendarWeekday
        self.hour = hour
        self.minute = minute
        self.isEnabled = isEnabled
    }

    /// launchd StartCalendarInterval Weekday (0 = Sunday, 1 = Monday ... 5 = Friday, 6 = Saturday)
    public var launchdWeekday: Int {
        max(0, min(6, calendarWeekday - 1))
    }

    public func nextRunDate(after now: Date = Date(), calendar: Calendar = .current) -> Date? {
        var components = DateComponents()
        components.weekday = calendarWeekday
        components.hour = hour
        components.minute = minute
        components.second = 0
        return calendar.nextDate(
            after: now,
            matching: components,
            matchingPolicy: .nextTime,
            direction: .forward
        )
    }

    public var weekdayName: String {
        let symbols = Calendar.current.weekdaySymbols
        let index = calendarWeekday - 1
        guard symbols.indices.contains(index) else { return "Friday" }
        return symbols[index]
    }

    public var formattedTime: String {
        String(format: "%02d:%02d", hour, minute)
    }
}

public enum EmailProviderType: String, Codable, CaseIterable, Sendable {
    case gmail = "Gmail (OAuth 2.0)"
    case imapSmtp = "IMAP / SMTP"
}

public struct IMAPSMTPConfig: Codable, Equatable, Sendable {
    public var email: String
    public var username: String
    public var imapHost: String
    public var imapPort: Int
    public var imapUseTLS: Bool
    public var smtpHost: String
    public var smtpPort: Int
    public var smtpUseTLS: Bool
    public var mailbox: String

    public static let empty = IMAPSMTPConfig(
        email: "",
        username: "",
        imapHost: "",
        imapPort: 993,
        imapUseTLS: true,
        smtpHost: "",
        smtpPort: 465,
        smtpUseTLS: true,
        mailbox: "INBOX"
    )

    public init(
        email: String = "",
        username: String = "",
        imapHost: String = "",
        imapPort: Int = 993,
        imapUseTLS: Bool = true,
        smtpHost: String = "",
        smtpPort: Int = 465,
        smtpUseTLS: Bool = true,
        mailbox: String = "INBOX"
    ) {
        self.email = email
        self.username = username
        self.imapHost = imapHost
        self.imapPort = imapPort
        self.imapUseTLS = imapUseTLS
        self.smtpHost = smtpHost
        self.smtpPort = smtpPort
        self.smtpUseTLS = smtpUseTLS
        self.mailbox = mailbox
    }

    public var effectiveUsername: String {
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? email.trimmingCharacters(in: .whitespacesAndNewlines) : trimmed
    }

    public var isConfigured: Bool {
        !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !imapHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !smtpHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var providerType: EmailProviderType
    public var gmailAddress: String
    public var imapConfig: IMAPSMTPConfig
    public var kindleEmail: String
    public var googleClientID: String
    public var format: DigestFormat
    public var schedule: ScheduleConfig
    public var coverFolderPath: String
    public var coverSelectionMode: CoverSelectionMode
    public var lastUsedCoverFileName: String?
    public var lookbackDays: Int
    public var filterPromotionalEmails: Bool
    public var gmailQueryOverride: String

    public static let defaultSettings = AppSettings(
        providerType: .gmail,
        gmailAddress: "",
        imapConfig: .empty,
        kindleEmail: "",
        googleClientID: "",
        format: .epub,
        schedule: ScheduleConfig(calendarWeekday: 6, hour: 15, minute: 0, isEnabled: true),
        coverFolderPath: "",
        coverSelectionMode: .sequential,
        lastUsedCoverFileName: nil,
        lookbackDays: 7,
        filterPromotionalEmails: true,
        gmailQueryOverride: ""
    )

    public init(
        providerType: EmailProviderType = .gmail,
        gmailAddress: String,
        imapConfig: IMAPSMTPConfig = .empty,
        kindleEmail: String,
        googleClientID: String,
        format: DigestFormat,
        schedule: ScheduleConfig,
        coverFolderPath: String,
        coverSelectionMode: CoverSelectionMode = .sequential,
        lastUsedCoverFileName: String? = nil,
        lookbackDays: Int,
        filterPromotionalEmails: Bool,
        gmailQueryOverride: String
    ) {
        self.providerType = providerType
        self.gmailAddress = gmailAddress
        self.imapConfig = imapConfig
        self.kindleEmail = kindleEmail
        self.googleClientID = googleClientID
        self.format = format
        self.schedule = schedule
        self.coverFolderPath = coverFolderPath
        self.coverSelectionMode = coverSelectionMode
        self.lastUsedCoverFileName = lastUsedCoverFileName
        self.lookbackDays = lookbackDays
        self.filterPromotionalEmails = filterPromotionalEmails
        self.gmailQueryOverride = gmailQueryOverride
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings.defaultSettings
        self.providerType = try c.decodeIfPresent(EmailProviderType.self, forKey: .providerType) ?? defaults.providerType
        self.gmailAddress = try c.decodeIfPresent(String.self, forKey: .gmailAddress) ?? defaults.gmailAddress
        self.imapConfig = try c.decodeIfPresent(IMAPSMTPConfig.self, forKey: .imapConfig) ?? defaults.imapConfig
        self.kindleEmail = try c.decodeIfPresent(String.self, forKey: .kindleEmail) ?? defaults.kindleEmail
        self.googleClientID = try c.decodeIfPresent(String.self, forKey: .googleClientID) ?? defaults.googleClientID
        self.format = try c.decodeIfPresent(DigestFormat.self, forKey: .format) ?? defaults.format
        self.schedule = try c.decodeIfPresent(ScheduleConfig.self, forKey: .schedule) ?? defaults.schedule
        self.coverFolderPath = try c.decodeIfPresent(String.self, forKey: .coverFolderPath) ?? defaults.coverFolderPath
        self.coverSelectionMode = try c.decodeIfPresent(CoverSelectionMode.self, forKey: .coverSelectionMode) ?? defaults.coverSelectionMode
        self.lastUsedCoverFileName = try c.decodeIfPresent(String.self, forKey: .lastUsedCoverFileName)
        self.lookbackDays = try c.decodeIfPresent(Int.self, forKey: .lookbackDays) ?? defaults.lookbackDays
        self.filterPromotionalEmails = try c.decodeIfPresent(Bool.self, forKey: .filterPromotionalEmails) ?? defaults.filterPromotionalEmails
        self.gmailQueryOverride = try c.decodeIfPresent(String.self, forKey: .gmailQueryOverride) ?? defaults.gmailQueryOverride
    }

    public var effectiveGmailQuery: String {
        let trimmed = gmailQueryOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let sources = [
            "substack.com",
            "beehiiv.com",
            "convertkit",
            "kit.com",
            "ck.page",
            "ghost.io",
            "ghost.org",
            "mailerlite.com",
            "mlsend.com",
            "flodesk.com",
            "buttondown.email",
            "buttondown.com",
            "getresponse.com",
            "\"View in browser\"",
            "\"Read in browser\"",
            "\"Read online\""
        ].joined(separator: " OR ")
        return "(\(sources)) newer_than:\(max(1, lookbackDays))d"
    }
}

public final class SettingsStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let key = "com.kindlesubstack.settings.v1"

    public init(defaults: UserDefaults = UserDefaults(suiteName: "com.kindlesubstack.app") ?? .standard) {
        self.defaults = defaults
    }

    public func load() -> AppSettings {
        var settings: AppSettings
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = decoded
        } else {
            settings = .defaultSettings
        }

        if let bundledClientID = Bundle.main.object(forInfoDictionaryKey: "GoogleOAuthClientID") as? String {
            let trimmed = bundledClientID.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                settings.googleClientID = trimmed
            }
        }
        return settings
    }

    public func save(_ settings: AppSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: key)
        }
    }
}
