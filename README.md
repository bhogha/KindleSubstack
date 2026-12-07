# Newsletters to Kindle

Native macOS SwiftUI menu bar and desktop app that collects your weekly email newsletters, cleans and formats them for e-ink, embeds article images, and delivers a Kindle Scribe-ready **EPUB 3** (with EPUB 2 cover compatibility) or **PDF** (with handwritten margin-note space) to your Kindle on a weekly schedule.

## Screenshots

| Dashboard & Article Preview | Settings |
| --- | --- |
| ![Dashboard](docs/screenshots/dashboard.png) | ![Settings](docs/screenshots/settings.png) |

## Features

- **Multi-Platform Newsletter Detection:** Automatically identifies and groups newsletters from **Substack**, **beehiiv**, **Kit (ConvertKit)**, **Ghost**, **MailerLite**, **Flodesk**, **Buttondown**, **GetResponse**, and other `List-Unsubscribe` / `List-Id` senders.
- **Gmail (OAuth 2.0) & Universal IMAP / SMTP:** Connect via Google loopback PKCE OAuth 2.0 or use any standard email provider (iCloud Mail, Fastmail, Yahoo, Outlook, custom servers) with built-in presets and Keychain-stored credentials.
- **EPUB 3 with Embedded Images:** Downloads remote article images, converts WebP/HEIC/AVIF/oversized images to Kindle-friendly JPEG/PNG, bundles them inside `OEBPS/images/`, and registers them in `content.opf` for full offline reading.
- **Kindle Scribe PDF Mode:** Optional PDF export with clean typography and wide right-hand margin space for handwritten Scribe notes.
- **Smart Promotional Filtering:** Automatically detects and unchecks discount/promo/Black Friday emails while letting you toggle any article in or out before compiling.
- **Custom Cover Rotation:** Point to a local folder of cover images for **Sequential** or **Random** weekly rotation (auto-cropped/resized to `1860 × 2480` JPEG for Kindle Scribe), or use the generated e-ink typography cover.
- **One-Click EPUB Preview:** Click **Preview** on the Dashboard to compile an EPUB locally and open it immediately in your Mac's EPUB reader before sending.
- **Headless Weekly Schedule:** Uses a native macOS `launchd` LaunchAgent (`--run-scheduled`) to compile and deliver your digest automatically (default: **Friday at 15:00** local time) with duplicate-week protection.

## Quick Start

1. **Install or build the app** (see [Building & Signing](#building--signing-the-macos-app) below) and open **Newsletters to Kindle**.
2. **Connect your email** in **Settings → Email Account**:
   - **Gmail (OAuth 2.0):** Enter your Google Cloud **Desktop App** OAuth Client ID (and optional Client Secret), **or** bake them into your local `.app` build via a gitignored `.env.local` file (`GOOGLE_OAUTH_CLIENT_ID=...` and optional `GOOGLE_OAUTH_CLIENT_SECRET=...`) before running `./scripts/build-app.sh`. Click **Login with Google** to authenticate (tokens are stored in macOS Keychain).
   - **IMAP / SMTP:** Pick a preset (**iCloud**, **Fastmail**, **Yahoo**, **Outlook**) or enter your IMAP/SMTP host, port, and app password, then click **Test IMAP & SMTP Connection**.
3. **Configure Kindle delivery:** Enter your `@kindle.com` address in **Settings → Kindle Delivery & Format**, and make sure your sending email address is listed in Amazon's **Approved Personal Document E-mail List**.
4. **Choose a cover folder (optional):** In **Settings → Cover Images Folder**, select a local folder of images and pick **Sequential** or **Random** rotation.
5. **Set your schedule:** Default is **Friday at 15:00** local time. Click **Apply Schedule** to install the `launchd` LaunchAgent (`~/Library/LaunchAgents/com.kindlesubstack.scheduler.plist`).

## Building & Signing the macOS `.app`

Requires Xcode (for SwiftUI macros) on macOS 14+:

```bash
./scripts/build-app.sh
```

This builds the release binary and packages `dist/Newsletters to Kindle.app`, automatically signing with an `Apple Development` or `Developer ID Application` certificate from your keychain (or ad-hoc `-` if none is found). To specify a signing identity explicitly:

```bash
CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build-app.sh
```

Then copy `dist/Newsletters to Kindle.app` into `/Applications` and open it.

## Project Structure

- `Sources/KindleSubstackCore/`: Core library (`Gmail/`, `Email/` IMAP & SMTP, `Compiler/` EPUB 3, image bundler & PDF, `Cover/`, `Scheduler/`, `Models/`, `Security/`).
- `Sources/KindleSubstack/`: SwiftUI desktop & menu bar app (`DashboardView`, `ArticlePreviewPane`, `HistoryView`, `SettingsView`, `MenuBarPopoverView`).
- `Tests/KindleSubstackTests/`: Unit tests for EPUB structure & image bundling, HTML cleaning, MIME building, newsletter filtering, and scheduling.
- `scripts/build-app.sh`: Release build, icon generation, `.env.local` injection, and code-signing script.

## Running Tests

```bash
swift test
```

## Privacy & Terms

- [Privacy Policy](PRIVACY.md)
- [Terms of Service](TERMS.md)
