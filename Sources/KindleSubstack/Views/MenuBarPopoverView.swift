import AppKit
import KindleSubstackCore
import SwiftUI

struct MenuBarPopoverView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "books.vertical.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Newsletters to Kindle")
                        .font(.headline)
                    Text(viewModel.currentDigestTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Circle()
                    .fill(viewModel.isEmailConnected ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                    .help(viewModel.isEmailConnected ? "Email connected" : "Email not connected")
            }

            Divider()

            HStack(spacing: 12) {
                if let jpeg = viewModel.coverPreviewJPEG,
                   let nsImage = NSImage(data: jpeg) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(3 / 4, contentMode: .fit)
                        .frame(width: 54, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                } else {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.secondary.opacity(0.15))
                        .frame(width: 54, height: 72)
                        .overlay(Image(systemName: "book.closed").foregroundStyle(.secondary))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Label("Next: \(viewModel.nextScheduledRunText)", systemImage: "clock")
                        .font(.caption)
                    Label("\(viewModel.includedArticleCount) articles ready", systemImage: "newspaper")
                        .font(.caption)
                    Label(viewModel.settings.kindleEmail, systemImage: "envelope")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            if let error = viewModel.errorBanner {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            } else if let status = viewModel.statusBanner {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.green)
                    .lineLimit(2)
            }

            Button {
                Task { await viewModel.sendTestDigestNow() }
            } label: {
                if viewModel.isBusy {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(viewModel.busyMessage)
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    Label("Send Test Digest Now", systemImage: "paperplane.fill")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(viewModel.isBusy || !viewModel.isEmailConnected)

            Divider()

            HStack {
                Button("Open Window") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("Refresh") {
                    Task { await viewModel.refreshNewsletters() }
                }
                .disabled(viewModel.isBusy || !viewModel.isEmailConnected)
                Spacer()
                Button("Quit") {
                    NSApp.terminate(nil)
                }
            }
            .buttonStyle(.borderless)
            .font(.callout)
        }
        .padding(14)
        .frame(width: 310)
    }
}
