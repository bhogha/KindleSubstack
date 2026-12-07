import Foundation

public enum DigestPipelineError: Error, LocalizedError {
    case noNewArticles
    case coverGenerationFailed
    case duplicateWeekSkipped(String)
    case imapNotConfigured

    public var errorDescription: String? {
        switch self {
        case .noNewArticles:
            return "No newsletter articles were found for this digest."
        case .coverGenerationFailed:
            return "Failed to generate cover JPEG."
        case .duplicateWeekSkipped(let weekKey):
            return "Digest for \(weekKey) was already sent."
        case .imapNotConfigured:
            return "IMAP / SMTP settings or password are missing."
        }
    }
}

public actor DigestPipeline {
    private let oauth: GoogleOAuthClient
    private let gmail: GmailAPIClient
    private let imap: IMAPClient
    private let smtp: SMTPClient
    private let historyStore: HistoryStore
    private let keychain: KeychainStore
    private let settingsStore: SettingsStore

    public init(
        oauth: GoogleOAuthClient = GoogleOAuthClient(),
        gmail: GmailAPIClient = GmailAPIClient(),
        imap: IMAPClient = IMAPClient(),
        smtp: SMTPClient = SMTPClient(),
        historyStore: HistoryStore = HistoryStore(),
        keychain: KeychainStore = KeychainStore(),
        settingsStore: SettingsStore = SettingsStore()
    ) {
        self.oauth = oauth
        self.gmail = gmail
        self.imap = imap
        self.smtp = smtp
        self.historyStore = historyStore
        self.keychain = keychain
        self.settingsStore = settingsStore
    }

    public func run(
        settings: AppSettings,
        preselectedArticles: [NewsletterArticle]? = nil,
        preselectedCoverJPEG: Data? = nil,
        coverTitle: String? = nil,
        customTitle: String? = nil,
        formatOverride: DigestFormat? = nil,
        sendToKindle: Bool = true,
        allowDuplicateWeek: Bool = false
    ) async throws -> DigestHistoryEntry {
        let now = Date()
        let outputFormat = formatOverride ?? settings.format
        let trimmedCustomTitle = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (trimmedCustomTitle?.isEmpty == false)
            ? trimmedCustomTitle!
            : WeekRangeFormatter.digestTitle(endingOn: now, daysBack: max(0, settings.lookbackDays - 1))
        let weekKey = WeekRangeFormatter.weekKey(for: now)

        if sendToKindle && !allowDuplicateWeek {
            let alreadySent = await historyStore.hasSentDigest(forWeekKey: weekKey)
            if alreadySent {
                let skipped = DigestHistoryEntry(
                    digestTitle: title,
                    weekKey: weekKey,
                    format: outputFormat,
                    articleCount: 0,
                    fileSizeBytes: 0,
                    status: .skippedDuplicate,
                    sentMessageIDs: [],
                    recipientEmail: settings.kindleEmail,
                    coverTitle: coverTitle
                )
                try await historyStore.append(skipped)
                throw DigestPipelineError.duplicateWeekSkipped(weekKey)
            }
        }

        let rawArticles: [NewsletterArticle]
        var gmailAccessToken: String? = nil
        var imapPassword: String? = nil

        switch settings.providerType {
        case .gmail:
            let bundledSecret = (Bundle.main.object(forInfoDictionaryKey: "GoogleOAuthClientSecret") as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let keychainSecret = try? keychain.getString(for: .googleClientSecret)
            let clientSecret = (bundledSecret?.isEmpty == false) ? bundledSecret : (keychainSecret?.isEmpty == false ? keychainSecret : nil)

            if preselectedArticles == nil || sendToKindle {
                gmailAccessToken = try await oauth.validAccessToken(
                    clientID: settings.googleClientID,
                    clientSecret: clientSecret
                )
            }

            if let preselectedArticles {
                rawArticles = preselectedArticles
            } else if let token = gmailAccessToken {
                rawArticles = try await gmail.fetchSubstackNewsletters(
                    accessToken: token,
                    query: settings.effectiveGmailQuery
                )
            } else {
                rawArticles = []
            }

        case .imapSmtp:
            let storedPassword = (try? keychain.getString(for: .imapPassword)) ?? ""
            imapPassword = storedPassword

            if let preselectedArticles {
                rawArticles = preselectedArticles
            } else {
                guard settings.imapConfig.isConfigured, !storedPassword.isEmpty else {
                    throw DigestPipelineError.imapNotConfigured
                }
                rawArticles = try await imap.fetchNewsletters(
                    config: settings.imapConfig,
                    password: storedPassword,
                    lookbackDays: settings.lookbackDays
                )
            }
        }

        let sentIDs = await historyStore.sentMessageIDs()
        let filteredArticles = rawArticles.filter { article in
            guard article.isIncluded else { return false }
            if settings.filterPromotionalEmails && article.isPromotional { return false }
            if !allowDuplicateWeek && sentIDs.contains(article.id) { return false }
            return true
        }

        guard !filteredArticles.isEmpty else {
            throw DigestPipelineError.noNewArticles
        }

        // Cover JPEG: use preselected, or pick from configured cover folder, or fallback to generated typography cover
        var resolvedCoverTitle = coverTitle
        let coverJPEG: Data
        if let preselectedCoverJPEG {
            coverJPEG = preselectedCoverJPEG
        } else if let picked = CoverFolderProvider.pickCover(
            from: settings.coverFolderPath,
            mode: settings.coverSelectionMode,
            lastUsedFileName: settings.lastUsedCoverFileName
        ) {
            coverJPEG = picked.jpegData
            resolvedCoverTitle = picked.fileName
            var updatedSettings = settings
            updatedSettings.lastUsedCoverFileName = picked.fileName
            settingsStore.save(updatedSettings)
        } else if let fallback = CoverImageProcessor.generateFallbackCoverJPEG(
            title: title,
            articleCount: filteredArticles.count
        ) {
            coverJPEG = fallback
            resolvedCoverTitle = "Generated E-Ink Cover"
        } else {
            throw DigestPipelineError.coverGenerationFailed
        }

        let compilerInput = EPUBCompilerInput(
            title: title,
            articles: filteredArticles,
            coverJPEG: coverJPEG,
            createdAt: now
        )

        let compiledData: Data
        switch outputFormat {
        case .epub:
            compiledData = try await EPUBBuilder.buildAsync(input: compilerInput)
        case .pdf:
            compiledData = try PDFBuilder.build(input: compilerInput)
        }

        let fileName = WeekRangeFormatter.fileName(for: title, format: outputFormat)
        let savedURL = try saveLocalCopy(data: compiledData, fileName: fileName)

        let sentMsgIDs = filteredArticles.map(\.id)
        if !sendToKindle {
            let entry = DigestHistoryEntry(
                digestTitle: title,
                weekKey: weekKey,
                format: outputFormat,
                articleCount: filteredArticles.count,
                fileSizeBytes: Int64(compiledData.count),
                status: .exportedLocally,
                sentMessageIDs: sentMsgIDs,
                recipientEmail: settings.kindleEmail,
                coverTitle: resolvedCoverTitle,
                localFilePath: savedURL.path
            )
            try await historyStore.append(entry)
            return entry
        }

        do {
            let bodyText = "Attached is your \(title) (\(filteredArticles.count) newsletter articles) compiled by Newsletters to Kindle."

            switch settings.providerType {
            case .gmail:
                guard let accessToken = gmailAccessToken else {
                    throw DigestPipelineError.noNewArticles
                }
                let tokens = await oauth.currentTokens()
                let fromEmail = tokens?.email ?? settings.gmailAddress
                _ = try await gmail.sendDigest(
                    accessToken: accessToken,
                    from: fromEmail,
                    to: settings.kindleEmail,
                    subject: title,
                    bodyText: bodyText,
                    attachmentData: compiledData,
                    attachmentFileName: fileName,
                    attachmentMIMEType: outputFormat.mimeType
                )

            case .imapSmtp:
                guard let password = imapPassword, settings.imapConfig.isConfigured, !password.isEmpty else {
                    throw DigestPipelineError.imapNotConfigured
                }
                try await smtp.sendDigest(
                    config: settings.imapConfig,
                    password: password,
                    to: settings.kindleEmail,
                    subject: title,
                    bodyText: bodyText,
                    attachmentData: compiledData,
                    attachmentFileName: fileName,
                    attachmentMIMEType: outputFormat.mimeType
                )
            }

            let entry = DigestHistoryEntry(
                digestTitle: title,
                weekKey: weekKey,
                format: outputFormat,
                articleCount: filteredArticles.count,
                fileSizeBytes: Int64(compiledData.count),
                status: .sent,
                sentMessageIDs: sentMsgIDs,
                recipientEmail: settings.kindleEmail,
                coverTitle: resolvedCoverTitle,
                localFilePath: savedURL.path
            )
            try await historyStore.append(entry)
            return entry
        } catch {
            let failedEntry = DigestHistoryEntry(
                digestTitle: title,
                weekKey: weekKey,
                format: outputFormat,
                articleCount: filteredArticles.count,
                fileSizeBytes: Int64(compiledData.count),
                status: .failed,
                sentMessageIDs: [],
                recipientEmail: settings.kindleEmail,
                coverTitle: resolvedCoverTitle,
                errorMessage: error.localizedDescription,
                localFilePath: savedURL.path
            )
            try? await historyStore.append(failedEntry)
            throw error
        }
    }

    private func saveLocalCopy(data: Data, fileName: String) throws -> URL {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KindleSubstack/Digests", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safeName = fileName.replacingOccurrences(of: ":", with: " -")
        let dest = dir.appendingPathComponent(safeName)
        try data.write(to: dest, options: .atomic)
        return dest
    }
}
