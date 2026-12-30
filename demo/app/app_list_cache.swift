import Foundation
import UIKit

/// Serializes disk access outside the main actor. Existing installations use
/// Documents/apps_cache.json and Documents/icons/<bundle ID>.png.
actor AppListCache {
    static let shared = AppListCache()
    private let root: URL?

    init(directory: URL? = nil) {
        root = directory
    }

    private var directory: URL { root ?? .documentsDirectory }

    private func iconURL(_ id: String, in folder: URL) -> URL? {
        guard !id.isEmpty, !id.contains("/") else { return nil }
        return folder.appendingPathComponent(id + ".png")
    }

    func loadApps() throws -> [InstalledApp] {
        try Task.checkCancellation()
        let url = directory.appendingPathComponent("apps_cache.json")
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode([InstalledApp].self, from: data)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    func saveApps(_ apps: [InstalledApp]) throws {
        guard !apps.isEmpty else { return }
        try Task.checkCancellation()
        let data = try JSONEncoder().encode(apps)
        try Task.checkCancellation()
        try data.write(to: directory.appendingPathComponent("apps_cache.json"), options: .atomic)
    }

    func loadIcons(_ ids: ArraySlice<String>) -> [String: UIImage] {
        let folder = directory.appendingPathComponent("icons", isDirectory: true)
        var images: [String: UIImage] = [:]
        for id in ids {
            if Task.isCancelled { break }
            guard let file = iconURL(id, in: folder) else { continue }
            images[id] = autoreleasepool {
                UIImage(contentsOfFile: file.path)?.preparingForDisplay()
            }
        }
        return images
    }

    func decodeArtwork(_ data: Data) -> UIImage? {
        guard !Task.isCancelled else { return nil }
        return UIImage(data: data)?.preparingForDisplay()
    }

    func saveIcons(_ images: [String: UIImage]) throws -> Int {
        guard !images.isEmpty else { return 0 }
        try Task.checkCancellation()
        let folder = directory.appendingPathComponent("icons", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var failures = 0
        for (id, image) in images {
            try Task.checkCancellation()
            guard let file = iconURL(id, in: folder) else {
                failures += 1
                continue
            }
            do {
                try autoreleasepool {
                    guard let data = image.pngData() else { throw CocoaError(.fileWriteUnknown) }
                    try data.write(to: file, options: .atomic)
                }
            } catch {
                failures += 1
            }
        }
        return failures
    }
}
