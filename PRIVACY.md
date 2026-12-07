# Privacy Policy — Newsletters to Kindle

**Last updated:** December 7, 2026

Newsletters to Kindle is a local macOS application that compiles your email newsletters into EPUB or PDF digests and sends them to your Kindle device.

## Data We Access

When you connect your email account, Newsletters to Kindle requests only the permissions needed to perform its core function:

- **Gmail (OAuth 2.0):**
  - `gmail.readonly`: Reads newsletter emails from your inbox to compile your digest.
  - `gmail.send`: Sends the compiled EPUB or PDF digest to your configured Send-to-Kindle email address.
  - `userinfo.email`: Displays your connected Gmail address in the app and uses it as the sender address.
- **IMAP / SMTP:** Connects directly from your Mac to your configured mail server to fetch newsletters and send your digest.

## How Data Is Stored & Processed

- **100% Local Processing:** All email fetching, HTML cleaning, image bundling, and EPUB/PDF compilation happen locally on your Mac. Newsletters to Kindle does not operate any backend servers and does not transmit your emails, contacts, or personal data to the developer or any third party.
- **Credentials & Tokens:** OAuth tokens, client secrets, and IMAP/SMTP passwords are stored locally in your macOS Keychain (`com.kindlesubstack.app`). App preferences and digest history are stored locally on your Mac.
- **External Image Requests:** When building an EPUB, the app downloads images referenced inside your newsletters directly from their original URLs so they can be embedded for offline reading on Kindle.

## Google API Limited Use Disclosure

Newsletters to Kindle's use and transfer to any other app of information received from Google APIs adheres to the [Google API Services User Data Policy](https://developers.google.com/terms/api-data-policy), including the Limited Use requirements.

## Data Retention & Deletion

You can disconnect your account at any time in **Settings → Email Account → Sign Out**, which removes your OAuth tokens from macOS Keychain, or delete your local app data from `~/Library/Application Support/KindleSubstack`.

## Contact

For questions or support, contact: `borarslan@gmail.com`
