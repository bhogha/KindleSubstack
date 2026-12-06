import Foundation

public enum CoverSelectionMode: String, Codable, CaseIterable, Sendable {
    case sequential = "Sequential"
    case random = "Random"
}

public struct PickedCover: Sendable {
    public let fileURL: URL
    public let fileName: String
    public let jpegData: Data

    public init(fileURL: URL, fileName: String, jpegData: Data) {
        self.fileURL = fileURL
        self.fileName = fileName
        self.jpegData = jpegData
    }
}

public enum CoverFolderProvider {
    private static let supportedExtensions: Set<String> = [
        "jpg", "jpeg", "png", "webp", "heic", "heif", "tiff", "tif", "bmp"
    ]

    public static func listImages(in folderPath: String) -> [URL] {
        let trimmed = folderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let folderURL = URL(fileURLWithPath: trimmed, isDirectory: true)
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return contents
            .filter { url in
                let ext = url.pathExtension.lowercased()
                return supportedExtensions.contains(ext)
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    public static func pickCover(
        from folderPath: String,
        mode: CoverSelectionMode,
        lastUsedFileName: String?
    ) -> PickedCover? {
        let images = listImages(in: folderPath)
        guard !images.isEmpty else { return nil }

        let orderedCandidates: [URL]
        switch mode {
        case .random:
            let nonRepeating = images.filter { $0.lastPathComponent != lastUsedFileName }
            let pool = nonRepeating.isEmpty ? images : nonRepeating
            var shuffled = pool.shuffled()
            if let first = shuffled.first {
                shuffled = [first] + images.filter { $0 != first }
            }
            orderedCandidates = shuffled
        case .sequential:
            if let lastUsedFileName,
               let idx = images.firstIndex(where: { $0.lastPathComponent == lastUsedFileName }) {
                let nextIdx = (idx + 1) % images.count
                orderedCandidates = Array(images[nextIdx...]) + Array(images[..<nextIdx])
            } else {
                orderedCandidates = images
            }
        }

        for url in orderedCandidates {
            if let raw = try? Data(contentsOf: url),
               let jpeg = CoverImageProcessor.convertToScribeJPEG(imageData: raw) {
                return PickedCover(fileURL: url, fileName: url.lastPathComponent, jpegData: jpeg)
            }
        }
        return nil
    }
}
