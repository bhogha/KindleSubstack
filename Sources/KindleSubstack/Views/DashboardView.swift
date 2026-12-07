import AppKit
import KindleSubstackCore
import SwiftUI
import UniformTypeIdentifiers

struct DashboardView: View {
    @Bindable var viewModel: AppViewModel
    @State private var showOAuthSetup = false
    @State private var selectedArticleID: String?
    @AppStorage("showArticlePreviewPane") private var showPreviewPane: Bool = false
    @State private var hostWindow: NSWindow?
    @State private var frameBeforePreview: NSRect?

    private let previewPaneWidth: CGFloat = 500

    var body: some View {
        VStack(spacing: 0) {
            if let error = viewModel.errorBanner {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(error)
                        .font(.callout)
                        .lineLimit(2)
                    Spacer()
                    Button("Dismiss") { viewModel.errorBanner = nil }
                        .buttonStyle(.borderless)
                }
                .padding(10)
                .background(Color.red.opacity(0.1))
            } else if let status = viewModel.statusBanner {
                HStack {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(status)
                        .font(.callout)
                    Spacer()
                    Button("Dismiss") { viewModel.statusBanner = nil }
                        .buttonStyle(.borderless)
                }
                .padding(10)
                .background(Color.green.opacity(0.1))
            }

            GeometryReader { geo in
                let leftWidth: CGFloat = 270
                let availableAfterLeft = max(320, geo.size.width - leftWidth - 1)
                let centerWidth: CGFloat = showPreviewPane
                    ? min(350, max(260, floor(availableAfterLeft * 0.44)))
                    : availableAfterLeft
                let previewWidth: CGFloat = max(200, availableAfterLeft - centerWidth - 1)

                HStack(alignment: .top, spacing: 0) {
                    // Left: Digest summary, schedule, cover preview, actions
                    VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Digest Name", text: $viewModel.digestTitle, prompt: Text(viewModel.defaultDigestTitle))
                            .textFieldStyle(.roundedBorder)
                            .font(.headline)

                        Label(viewModel.nextScheduledRunText, systemImage: "calendar.badge.clock")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Picker("Format", selection: $viewModel.settings.format) {
                            Text("EPUB").tag(DigestFormat.epub)
                            Text("PDF").tag(DigestFormat.pdf)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .controlSize(.small)
                        .onChange(of: viewModel.settings.format) { _, _ in
                            viewModel.saveFormatSetting()
                        }
                    }

                    // Cover preview
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Kindle Scribe Cover")
                            .font(.headline)

                        ZStack {
                            if let jpeg = viewModel.coverPreviewJPEG,
                               let nsImage = NSImage(data: jpeg) {
                                Image(nsImage: nsImage)
                                    .resizable()
                                    .aspectRatio(3 / 4, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .shadow(radius: 4)
                            } else {
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(Color.secondary.opacity(0.12))
                                    .aspectRatio(3 / 4, contentMode: .fit)
                                    .overlay {
                                        VStack(spacing: 8) {
                                            Image(systemName: "book.closed")
                                                .font(.largeTitle)
                                                .foregroundStyle(.secondary)
                                            Text("No cover loaded")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                            }
                        }
                        .frame(width: 180, height: 240)

                        if let coverTitle = viewModel.currentCoverName {
                            Text(coverTitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        HStack(spacing: 8) {
                            if viewModel.settings.coverFolderPath.isEmpty {
                                Button("Choose Folder…") {
                                    let panel = NSOpenPanel()
                                    panel.canChooseFiles = false
                                    panel.canChooseDirectories = true
                                    panel.allowsMultipleSelection = false
                                    if panel.runModal() == .OK, let url = panel.url {
                                        viewModel.setCoverFolder(url: url)
                                    }
                                }
                            } else {
                                Button("Next Cover") {
                                    viewModel.pickCoverFromFolder()
                                }
                            }
                            Button("Select Image…") {
                                let panel = NSOpenPanel()
                                panel.allowedContentTypes = [.image]
                                panel.allowsMultipleSelection = false
                                panel.canChooseDirectories = false
                                if panel.runModal() == .OK, let url = panel.url {
                                    viewModel.loadLocalCover(from: url)
                                }
                            }
                            Button("Fallback") {
                                viewModel.generateFallbackPreview()
                            }
                        }
                        .controlSize(.small)
                    }

                    Spacer()

                    VStack(spacing: 8) {
                        Button {
                            Task { await viewModel.sendTestDigestNow() }
                        } label: {
                            Label("Send Test Digest Now", systemImage: "paperplane.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(viewModel.isBusy || !viewModel.isEmailConnected)

                        Button {
                            Task { await viewModel.previewEPUBDigest() }
                        } label: {
                            Label("Preview", systemImage: "book.pages")
                                .frame(maxWidth: .infinity)
                        }
                        .controlSize(.regular)
                        .disabled(viewModel.isBusy || !viewModel.isEmailConnected)
                    }

                    if viewModel.isBusy {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text(viewModel.busyMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding()
                .frame(width: leftWidth)
                .frame(maxHeight: .infinity, alignment: .top)

                Divider()

                // Center: Detected Substacks list
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Detected Newsletters (Last \(viewModel.settings.lookbackDays) Days)")
                                    .font(.headline)
                                Text("\(viewModel.includedArticleCount) of \(viewModel.articles.count) selected for digest")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle(isOn: $showPreviewPane) {
                                Label("Preview", systemImage: "sidebar.right")
                            }
                            .toggleStyle(.button)
                            .help("Toggle Article Preview Pane")
                        }

                        HStack(spacing: 8) {
                            Button {
                                Task { await viewModel.refreshNewsletters() }
                            } label: {
                                Label(viewModel.isBusy ? "Refreshing…" : "Refresh", systemImage: "arrow.clockwise")
                            }
                            .disabled(viewModel.isBusy || !viewModel.isEmailConnected)

                            if viewModel.isBusy {
                                ProgressView()
                                    .controlSize(.small)
                                Text(viewModel.busyMessage)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding([.top, .horizontal])

                    if !viewModel.isEmailConnected {
                        if viewModel.settings.providerType == .gmail {
                            ContentUnavailableView {
                                Label("Gmail Not Connected", systemImage: "envelope.badge.shield.half.filled")
                            } description: {
                                Text("Connect \(viewModel.settings.gmailAddress) to fetch your newsletters.")
                            } actions: {
                                Button("Connect Gmail") {
                                    if viewModel.settings.googleClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        showOAuthSetup = true
                                    } else {
                                        Task { await viewModel.connectGmail() }
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            ContentUnavailableView(
                                "IMAP / SMTP Not Configured",
                                systemImage: "envelope.badge",
                                description: Text("Open Settings → Email Account to enter your IMAP & SMTP server details and password.")
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    } else if viewModel.isBusy && viewModel.articles.isEmpty {
                        VStack(spacing: 12) {
                            ProgressView()
                                .controlSize(.regular)
                            Text(viewModel.busyMessage.isEmpty ? "Scanning inbox for newsletters…" : viewModel.busyMessage)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if viewModel.articles.isEmpty {
                        ContentUnavailableView(
                            "No Newsletters Loaded",
                            systemImage: "newspaper",
                            description: Text("Click Refresh to scan your inbox for newsletters from the last \(viewModel.settings.lookbackDays) days.")
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List(selection: $selectedArticleID) {
                            ForEach($viewModel.articles) { $article in
                                HStack(alignment: .top, spacing: 10) {
                                    Toggle("", isOn: $article.isIncluded)
                                        .labelsHidden()
                                        .padding(.top, 2)

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack {
                                            Text(article.publication)
                                                .font(.caption.bold())
                                                .foregroundStyle(.secondary)
                                            Text(article.platform.rawValue)
                                                .font(.caption2)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Color.secondary.opacity(0.14))
                                                .foregroundStyle(.secondary)
                                                .clipShape(Capsule())
                                            if article.isPromotional {
                                                Text(article.promotionReason ?? "Promo Filtered")
                                                    .font(.caption2)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 1)
                                                    .background(Color.orange.opacity(0.18))
                                                    .foregroundStyle(.orange)
                                                    .clipShape(Capsule())
                                            }
                                            Spacer()
                                            Text(article.date, style: .date)
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                        }

                                        Text(article.title)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(article.isIncluded ? .primary : .secondary)

                                        if !article.plainTextSummary.isEmpty {
                                            Text(article.plainTextSummary)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(2)
                                        }
                                    }
                                }
                                .padding(.vertical, 4)
                                .tag(article.id)
                            }
                        }
                        .listStyle(.inset)
                    }
                }
                .frame(width: centerWidth)
                .frame(maxHeight: .infinity, alignment: .top)

                // Right: Optional Article Content Preview Pane
                if showPreviewPane {
                    Divider()

                    if let selectedID = selectedArticleID,
                       let index = viewModel.articles.firstIndex(where: { $0.id == selectedID }) {
                        ArticlePreviewPane(article: $viewModel.articles[index]) {
                            showPreviewPane = false
                        }
                        .frame(width: previewWidth)
                        .frame(maxHeight: .infinity, alignment: .topLeading)
                    } else {
                        ContentUnavailableView(
                            "Select a Newsletter",
                            systemImage: "doc.text.magnifyingglass",
                            description: Text("Click any newsletter in the list to preview its cleaned article content here.")
                        )
                        .padding(.horizontal, 12)
                        .frame(width: previewWidth)
                        .frame(maxHeight: .infinity)
                    }
                }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(
            WindowAccessor { window in
                if hostWindow !== window {
                    hostWindow = window
                    updateWindowWidth(forPreview: showPreviewPane)
                }
            }
        )
        .onChange(of: showPreviewPane) { _, isShown in
            updateWindowWidth(forPreview: isShown)
        }
        .sheet(isPresented: $showOAuthSetup) {
            GoogleOAuthSetupSheet(viewModel: viewModel)
        }
    }

    private func updateWindowWidth(forPreview isShown: Bool) {
        guard let window = hostWindow,
              !window.styleMask.contains(.fullScreen) else {
            return
        }

        DispatchQueue.main.async {
            if isShown {
                window.minSize = NSSize(width: 1020, height: 580)
                if frameBeforePreview == nil {
                    frameBeforePreview = window.frame
                }
                var newFrame = window.frame
                let targetWidth = max(newFrame.size.width + previewPaneWidth, 1250)
                if let visible = window.screen?.visibleFrame {
                    newFrame.size.width = min(targetWidth, visible.width)
                    if newFrame.maxX > visible.maxX {
                        newFrame.origin.x = max(visible.minX, visible.maxX - newFrame.size.width)
                    }
                } else {
                    newFrame.size.width = targetWidth
                }
                window.setFrame(newFrame, display: true, animate: true)
            } else {
                window.minSize = NSSize(width: 640, height: 580)
                if let saved = frameBeforePreview {
                    window.setFrame(saved, display: true, animate: true)
                    frameBeforePreview = nil
                } else {
                    var newFrame = window.frame
                    newFrame.size.width = max(780, newFrame.size.width - previewPaneWidth)
                    window.setFrame(newFrame, display: true, animate: true)
                }
            }
        }
    }
}

private struct WindowAccessor: NSViewRepresentable {
    let onWindowAvailable: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                onWindowAvailable(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window {
                onWindowAvailable(window)
            }
        }
    }
}
