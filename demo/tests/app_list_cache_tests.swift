// From demo/ on Apple silicon:
// SDK="$(xcrun --sdk macosx --show-sdk-path)"
// SUPPORT="$SDK/System/iOSSupport"
// xcrun swiftc -sdk "$SDK" -target arm64-apple-ios27.0-macabi \
//   -F "$SUPPORT/System/Library/Frameworks" -I "$SUPPORT/usr/include" -L "$SUPPORT/usr/lib" \
//   app/app_list{,_cache}.swift tests/app_list_cache_tests.swift -o /tmp/app_list_cache_tests
import Foundation
import UIKit

@main
struct AppListCacheTests {
    static func main() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let cache = AppListCache(directory: root)
        let json = root.appendingPathComponent("apps_cache.json")
        let missing = try await cache.loadApps()
        precondition(missing.isEmpty)
        try Data("[]".utf8).write(to: json)
        let empty = try await cache.loadApps()
        precondition(empty.isEmpty)

        let legacy = #"[{"bundleID":"com.example.0","name":"测试 0","version":"1.2","build":"42","applicationType":"","trackID":0}]"#
        try Data(legacy.utf8).write(to: json)
        let apps = (0..<316).map {
            InstalledApp(bundleID: "com.example.\($0)", name: "测试 \($0)", version: "1.2",
                         build: "42", applicationType: "", trackID: Int64($0))
        }
        let original = try await cache.loadApps()
        precondition(original == [apps[0]])
        try Data("[".utf8).write(to: json)
        do {
            _ = try await cache.loadApps()
            preconditionFailure("Truncated JSON accepted")
        } catch is DecodingError {}
        try await cache.saveApps(apps)
        try await cache.saveApps([])
        let stored = try JSONDecoder().decode([InstalledApp].self, from: Data(contentsOf: json))
        precondition(stored == apps)

        let folder = root.appendingPathComponent("icons")
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
        guard let icon = await cache.decodeArtwork(png) else { preconditionFailure("PNG rejected") }
        let junk = Data("invalid".utf8)
        let rejected = await cache.decodeArtwork(junk)
        precondition(rejected == nil)
        let saved = try await cache.saveIcons(["com.example.0": icon])
        precondition(saved == 0)
        try junk.write(to: folder.appendingPathComponent("corrupt.png"))
        try png.write(to: folder.appendingPathComponent("com.apple.example.png"))
        let ids = ["excluded", "com.example.0", "corrupt", "absent", "com.apple.example"]
        let hits = await cache.loadIcons(ids.dropFirst())
        precondition(Set(hits.keys) == ["com.example.0", "com.apple.example"])
        precondition(hits["com.example.0"]?.cgImage?.width == 1)

        // A single unwritable destination must not lose the rest of the batch.
        try files.createDirectory(at: folder.appendingPathComponent("blocked.png"), withIntermediateDirectories: false)
        let failures = try await cache.saveIcons(["blocked": icon, "valid": icon])
        let valid = await cache.loadIcons(["valid"])
        precondition(failures == 1 && valid.count == 1)
        let invalidNames = try await cache.saveIcons(["": icon, "nested/name": icon])
        precondition(invalidNames == 2)

        // Cancel before entering the actor, independently of scheduling speed.
        try await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                try await cache.saveApps(original)
                preconditionFailure("Cancelled write succeeded")
            } catch is CancellationError {}
            do {
                _ = try await cache.saveIcons(["cancelled": icon])
                preconditionFailure("Cancelled image write succeeded")
            } catch is CancellationError {}
            let cancelled = await cache.loadIcons(ids[...])
            precondition(cancelled.isEmpty)
        }.value
        precondition(!files.fileExists(atPath: folder.appendingPathComponent("cancelled.png").path))
        let restored = try await AppListCache(directory: root).loadApps()
        precondition(restored == apps)
        print("App list cache tests passed")
    }
}
