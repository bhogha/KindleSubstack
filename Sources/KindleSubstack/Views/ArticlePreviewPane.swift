import AppKit
import KindleSubstackCore
import SwiftUI
import WebKit

struct ArticlePreviewPane: View {
    @Binding var article: NewsletterArticle
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(article.publication.uppercased())
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        Text("•")
                            .foregroundStyle(.secondary)
                        Text(article.date, style: .date)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Text(article.title)
                        .font(.title3.bold())
                        .lineLimit(2)
                        .textSelection(.enabled)
                }

                Spacer()

                HStack(spacing: 8) {
                    Toggle("Include", isOn: $article.isIncluded)
                        .toggleStyle(.checkbox)

                    if let webURL = article.webURL {
                        Button {
                            NSWorkspace.shared.open(webURL)
                        } label: {
                            Image(systemName: "safari")
                        }
                        .help("Open in Browser")
                    }

                    Button {
                        onClose()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Hide Preview Pane")
                }
            }
            .padding()
            .background(.bar)

            Divider()

            ArticleWebView(htmlBody: article.cleanedXHTMLBody, title: article.title)
        }
        .frame(minWidth: 340, idealWidth: 440, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct ArticleWebView: NSViewRepresentable {
    let htmlBody: String
    let title: String

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
          <meta charset="utf-8">
          <style>
            :root {
              color-scheme: light dark;
            }
            body {
              font-family: "Georgia", "Palatino", serif;
              font-size: 15px;
              line-height: 1.6;
              margin: 20px 24px 36px 24px;
              max-width: 680px;
              color: #1c1c1e;
            }
            @media (prefers-color-scheme: dark) {
              body { color: #e5e5ea; }
              a { color: #64b5f6; }
              blockquote { border-left-color: #636366; color: #aeaeb2; }
              pre, code { background-color: #2c2c2e; }
            }
            h1, h2, h3, h4 {
              font-family: "Georgia", serif;
              line-height: 1.28;
              margin-top: 1.2em;
              margin-bottom: 0.45em;
            }
            p {
              margin: 0 0 0.9em 0;
              text-align: justify;
            }
            blockquote {
              margin: 1em 0;
              padding: 0.2em 0 0.2em 1em;
              border-left: 3px solid #999;
              font-style: italic;
            }
            img {
              max-width: 100%;
              height: auto;
              border-radius: 6px;
              margin: 0.8em 0;
            }
            pre {
              padding: 10px 12px;
              border-radius: 6px;
              background-color: #f4f4f6;
              overflow-x: auto;
            }
            code {
              font-family: ui-monospace, Menlo, monospace;
              font-size: 0.88em;
            }
            hr {
              border: none;
              border-top: 1px solid rgba(128,128,128,0.3);
              margin: 1.4em 0;
            }
          </style>
        </head>
        <body>
          \(htmlBody)
        </body>
        </html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }
}
