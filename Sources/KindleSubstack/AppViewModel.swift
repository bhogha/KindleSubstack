import AppKit
import Foundation
import KindleSubstackCore
import Observation

@MainActor
@Observable
public final class AppViewModel {
    public var settings: AppSettings
    public var googleClientSecret: String = ""
    public var digestTitle: String = ""

    public var articles: [NewsletterArticle] = []
    public var currentCoverName: String?
    public var coverPreviewJPEG: Data?

    public var history: [DigestHistoryEntry] = []

    public var isGmailConnected: Bool = false
    public var connectedEmail: String?
    public var isLaunchAgentInstalled: Bool = false

    public var isBusy: Bool = false
    public var busyMessage: String = ""
    public var statusBanner: String?
    public var errorBanner: String?

    private let settingsStore = SettingsStore()
    private let keychain = KeychainStore()
    private let oauth = GoogleOAuthClient()
    private let gmail = GmailAPIClient()
    private let historyStore = HistoryStore()
    private let launchAgent = LaunchAgentManager()
    private let pipeline = DigestPipeline()

    public init() {
        let loadedSettings = settingsStore.load()
        self.settings = loadedSettings
        self.digestTitle = WeekRangeFormatter.digestTitle(
            endingOn: Date(),
            daysBack: max(0, loadedSettings.lookbackDays - 1)
        )
        let keychainSecret = (try? keychain.getString(for: .googleClientSecret)) ?? ""
        if !keychainSecret.isEmpty {
            self.googleClientSecret = keychainSecret
        } else if let bundledSecret = Bundle.main.object(forInfoDictionaryKey: "GoogleOAuthClientSecret") as? String {
            self.googleClientSecret = bundledSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        self.isLaunchAgentInstalled = launchAgent.isInstalled()

        if !settings.coverFolderPath.isEmpty {
            pickCoverFromFolder()
        }

        Task {
            await reloadConnectionAndHistory()
        }
    }

    public func reloadConnectionAndHistory() async {
        let tokens = await oauth.currentTokens()
        isGmailConnected = tokens != nil
        connectedEmail = tokens?.email ?? settings.gmailAddress
        history = await historyStore.loadEntries()
        isLaunchAgentInstalled = launchAgent.isInstalled()
    }

    public func saveFormatSetting() {
        settingsStore.save(settings)
    }

    public func saveSettings() {
        settingsStore.save(settings)
        do {
            let trimmedSecret = googleClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedSecret.isEmpty {
                try keychain.delete(key: .googleClientSecret)
            } else {
                try keychain.setString(trimmedSecret, for: .googleClientSecret)
            }
            statusBanner = "Settings saved."
            errorBanner = nil
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func applySchedule() {
        saveSettings()
        do {
            try launchAgent.installOrUpdate(schedule: settings.schedule)
            isLaunchAgentInstalled = launchAgent.isInstalled()
            statusBanner = settings.schedule.isEnabled
                ? "Scheduled for \(settings.schedule.weekdayName) at \(settings.schedule.formattedTime)."
                : "Automatic schedule disabled."
            errorBanner = nil
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func connectGmail() async {
        saveSettings()
        isBusy = true
        busyMessage = "Waiting for Google sign-in in browser..."
        errorBanner = nil
        defer { isBusy = false }

        do {
            let secret = googleClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
            let tokens = try await oauth.authenticate(
                clientID: settings.googleClientID,
                clientSecret: secret.isEmpty ? nil : secret,
                loginHint: settings.gmailAddress
            )
            isGmailConnected = true
            connectedEmail = tokens.email ?? settings.gmailAddress
            if let email = tokens.email, !email.isEmpty {
                settings.gmailAddress = email
                settingsStore.save(settings)
            }
            statusBanner = "Connected Gmail: \(connectedEmail ?? settings.gmailAddress)"
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func disconnectGmail() async {
        do {
            try await oauth.disconnect()
            isGmailConnected = false
            connectedEmail = nil
            statusBanner = "Disconnected Gmail."
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func refreshNewsletters() async {
        isBusy = true
        busyMessage = "Fetching Substack newsletters from Gmail..."
        errorBanner = nil
        defer { isBusy = false }

        do {
            let secret = googleClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
            let token = try await oauth.validAccessToken(
                clientID: settings.googleClientID,
                clientSecret: secret.isEmpty ? nil : secret
            )
            let fetched = try await gmail.fetchSubstackNewsletters(
                accessToken: token,
                query: settings.effectiveGmailQuery
            )
            articles = fetched
            statusBanner = "Found \(fetched.count) Substack emails (\(includedArticleCount) selected)."
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public var folderImageCount: Int {
        CoverFolderProvider.listImages(in: settings.coverFolderPath).count
    }

    public func setCoverFolder(url: URL) {
        settings.coverFolderPath = url.path
        settings.lastUsedCoverFileName = nil
        settingsStore.save(settings)
        pickCoverFromFolder()
        if coverPreviewJPEG != nil {
            statusBanner = "Cover folder set (\(folderImageCount) images found)."
            errorBanner = nil
        }
    }

    public func clearCoverFolder() {
        settings.coverFolderPath = ""
        settings.lastUsedCoverFileName = nil
        settingsStore.save(settings)
        currentCoverName = nil
        coverPreviewJPEG = nil
        statusBanner = "Cover folder cleared."
    }

    public func pickCoverFromFolder() {
        guard !settings.coverFolderPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorBanner = "Choose a cover folder in Settings → Cover Folder first."
            return
        }
        if let picked = CoverFolderProvider.pickCover(
            from: settings.coverFolderPath,
            mode: settings.coverSelectionMode,
            lastUsedFileName: settings.lastUsedCoverFileName
        ) {
            coverPreviewJPEG = picked.jpegData
            currentCoverName = picked.fileName
            settings.lastUsedCoverFileName = picked.fileName
            settingsStore.save(settings)
            errorBanner = nil
        } else {
            errorBanner = "No supported images (.jpg, .png, .webp, .heic) found in folder."
            generateFallbackPreview()
        }
    }

    public func generateFallbackPreview() {
        coverPreviewJPEG = CoverImageProcessor.generateFallbackCoverJPEG(
            title: currentDigestTitle,
            articleCount: max(1, includedArticleCount)
        )
        currentCoverName = "Generated E-Ink Cover"
    }

    public func loadLocalCover(from url: URL) {
        do {
            let raw = try Data(contentsOf: url)
            if let jpeg = CoverImageProcessor.convertToScribeJPEG(imageData: raw) {
                coverPreviewJPEG = jpeg
                currentCoverName = url.lastPathComponent
                statusBanner = "Loaded custom cover: \(url.lastPathComponent)"
                errorBanner = nil
            } else {
                errorBanner = "Could not convert \(url.lastPathComponent) to JPEG."
            }
        } catch {
            errorBanner = "Failed to read image: \(error.localizedDescription)"
        }
    }

    public func sendTestDigestNow() async {
        await runDigest(sendToKindle: true, allowDuplicateWeek: true)
    }

    public func exportLocalDigest() async {
        await runDigest(sendToKindle: false, allowDuplicateWeek: true)
    }

    private func runDigest(sendToKindle: Bool, allowDuplicateWeek: Bool) async {
        saveSettings()
        isBusy = true
        busyMessage = sendToKindle ? "Compiling & sending digest to Kindle..." : "Compiling local digest..."
        errorBanner = nil
        defer { isBusy = false }

        do {
            let entry = try await pipeline.run(
                settings: settings,
                preselectedArticles: articles.isEmpty ? nil : articles,
                preselectedCoverJPEG: coverPreviewJPEG,
                coverTitle: currentCoverName,
                customTitle: currentDigestTitle,
                sendToKindle: sendToKindle,
                allowDuplicateWeek: allowDuplicateWeek
            )
            history = await historyStore.loadEntries()
            if sendToKindle {
                statusBanner = "Sent \"\(entry.digestTitle)\" (\(entry.articleCount) articles) to \(entry.recipientEmail)."
            } else {
                statusBanner = "Exported \"\(entry.digestTitle)\" locally."
            }
        } catch {
            history = await historyStore.loadEntries()
            errorBanner = error.localizedDescription
        }
    }

    public var includedArticleCount: Int {
        articles.filter(\.isIncluded).count
    }

    public var defaultDigestTitle: String {
        WeekRangeFormatter.digestTitle(endingOn: Date(), daysBack: max(0, settings.lookbackDays - 1))
    }

    public var currentDigestTitle: String {
        let trimmed = digestTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultDigestTitle : trimmed
    }

    public var nextScheduledRunText: String {
        guard settings.schedule.isEnabled,
              let next = settings.schedule.nextRunDate() else {
            return "Disabled"
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: next)
    }
}
