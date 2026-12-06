import AppKit
import KindleSubstackCore
import SwiftUI

struct HistoryView: View {
    @Bindable var viewModel: AppViewModel

    private static let sizeFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if viewModel.history.isEmpty {
                ContentUnavailableView(
                    "No Digests Yet",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Your sent and locally exported weekly digests will appear here.")
                )
            } else {
                List(viewModel.history) { entry in
                    HStack(alignment: .center, spacing: 12) {
                        statusIcon(for: entry.status)
                            .font(.title3)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.digestTitle)
                                .font(.headline)
                            HStack(spacing: 8) {
                                Text(entry.createdAt, style: .date)
                                Text("•")
                                Text("\(entry.articleCount) articles")
                                Text("•")
                                Text(Self.sizeFormatter.string(fromByteCount: entry.fileSizeBytes))
                                Text("•")
                                Text(entry.format.rawValue)
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)

                            if let error = entry.errorMessage {
                                Text(error)
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                            }
                        }

                        Spacer()

                        Text(entry.status.rawValue)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(statusColor(for: entry.status).opacity(0.15))
                            .foregroundStyle(statusColor(for: entry.status))
                            .clipShape(Capsule())

                        if let path = entry.localFilePath,
                           FileManager.default.fileExists(atPath: path) {
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                            } label: {
                                Image(systemName: "folder")
                            }
                            .buttonStyle(.borderless)
                            .help("Reveal in Finder")
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.inset)
            }
        }
    }

    @ViewBuilder
    private func statusIcon(for status: DeliveryStatus) -> some View {
        switch status {
        case .sent:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .exportedLocally:
            Image(systemName: "arrow.down.doc.fill").foregroundStyle(.blue)
        case .skippedDuplicate:
            Image(systemName: "arrow.uturn.left.circle.fill").foregroundStyle(.orange)
        }
    }

    private func statusColor(for status: DeliveryStatus) -> Color {
        switch status {
        case .sent: return .green
        case .failed: return .red
        case .exportedLocally: return .blue
        case .skippedDuplicate: return .orange
        }
    }
}
