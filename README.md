# KindleSubstack

Native macOS SwiftUI menu bar and desktop app that compiles weekly Substack email newsletters into a Kindle Scribe-ready **EPUB 3** (with EPUB 2 cover compatibility) or **PDF** (with handwritten margin-note space) and emails it to your Kindle every Friday at 15:00 local time.

## Quick Start

1. Open `Package.swift` in Xcode (or run `swift run KindleSubstack` from this directory).
2. In **Settings → Gmail OAuth 2.0**:
   - Enter your Google Cloud **Desktop App** OAuth Client ID (and optional Client Secret), **or** bake them into your local `.app` build via a gitignored `.env.local` file (`GOOGLE_OAUTH_CLIENT_ID=...` and optional `GOOGLE_OAUTH_CLIENT_SECRET=...`) before running `./scripts/build-app.sh`.
   - Click **Connect Gmail** to authenticate your Gmail account via loopback PKCE OAuth (tokens are stored in macOS Keychain).
3. In **Settings → Cover Images Folder**:
   - Choose your local folder of cover images and pick **Sequential** or **Random** weekly rotation (images are automatically resized/cropped to `1860 × 2480` JPEG for Kindle Scribe).
4. In **Settings → Weekly Schedule**:
   - Default is **Friday at 15:00** local time. Click **Apply Schedule** to install the `launchd` LaunchAgent (`~/Library/LaunchAgents/com.kindlesubstack.scheduler.plist`), which invokes the app headlessly with `--run-scheduled`.
5. Make sure your Gmail address is listed in Amazon's **Approved Personal Document E-mail List** for your `@kindle.com` address.

## Building & Signing the macOS `.app`

Build a standalone `dist/KindleSubstack.app` bundle:

```bash
./scripts/build-app.sh
```

To sign with your Apple Developer certificate (and hardened runtime entitlements in `Resources/KindleSubstack.entitlements`):

```bash
CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build-app.sh
```

Then drag `dist/KindleSubstack.app` into `/Applications` and open it.

## Running Tests

```bash
swift test
```
