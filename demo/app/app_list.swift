import Foundation
import CoreFoundation

/// The header and error card share one presentation decision. Being idle
/// or in the middle of a check isn't evidence of a failed check.
struct AppListFeedback {
    enum Status: Equatable {
        case quiet
        case ready
        case reading
        case deviceFailure(String)
        case listFailure(String)
    }

    private var attempt: UUID?
    private var failure: String?

    mutating func beginPreparation() -> UUID {
        let id = UUID()
        attempt = id
        failure = nil
        return id
    }

    mutating func finishPreparation(_ id: UUID, succeeded: Bool, message: String?) {
        guard attempt == id else { return }
        attempt = nil
        let reason = message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        failure = succeeded ? nil : (reason.isEmpty ? "设备准备失败" : reason)
    }

    func status(ready: Bool, busy: Bool, reading: Bool, listError: String?) -> Status {
        guard !busy, attempt == nil else { return .quiet }
        guard ready else { return failure.map(Status.deviceFailure) ?? .quiet }
        if reading { return .reading }
        if let listError, !listError.isEmpty { return .listFailure(listError) }
        return .ready
    }
}

struct InstalledApp: Identifiable, Hashable, Codable, Sendable {
    let bundleID: String
    let name: String
    let version: String
    let build: String
    let applicationType: String
    let trackID: Int64

    var id: String { bundleID }
    var isSystemApp: Bool { bundleID.hasPrefix("com.apple.") }

    func isVisible(showSystemApps: Bool, showSideloaded: Bool) -> Bool {
        if isSystemApp { return showSystemApps }
        return trackID > 0 || showSideloaded
    }
}

// Bundle identifiers cannot contain newlines. A stable order avoids rewriting an unchanged set.
struct AppFavorites: RawRepresentable, Equatable {
    private(set) var ids: Set<String>

    init(rawValue: String = "") {
        ids = Set(rawValue.split(separator: "\n").map(String.init))
    }

    var rawValue: String { ids.sorted().joined(separator: "\n") }

    mutating func toggle(_ id: String) {
        if !ids.insert(id).inserted { ids.remove(id) }
    }
}

struct AppSearchIndex: Sendable {
    private struct Keys: Sendable {
        var pinyin = ""
        var initials = ""
    }

    private var keysByName = [String: Keys]()

    func isReady(for apps: [InstalledApp]) -> Bool {
        apps.allSatisfy { keysByName[$0.name] != nil }
    }

    // Transliterate once per distinct name, away from UI updates and keystrokes.
    @concurrent
    func updated(for apps: [InstalledApp]) async -> Self? {
        var index = Self()
        for app in apps where index.keysByName[app.name] == nil {
            if Task.isCancelled { return nil }
            index.keysByName[app.name] = keysByName[app.name] ?? Self.keys(for: app.name)
        }
        return index
    }

    func results(in apps: [InstalledApp], query: String, favorites: AppFavorites) -> [InstalledApp] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let phonetic = text.filter { $0.isLetter || $0.isNumber }
        if text.isEmpty && favorites.ids.isEmpty { return apps }
        var pinned = [InstalledApp]()
        var others = [InstalledApp]()
        for app in apps {
            if !text.isEmpty && !app.name.lowercased().contains(text) && !app.bundleID.lowercased().contains(text) {
                guard !phonetic.isEmpty, let keys = keysByName[app.name],
                      keys.initials.contains(phonetic) || keys.pinyin.contains(phonetic) else { continue }
            }
            if favorites.ids.contains(app.id) {
                pinned.append(app)
            } else {
                others.append(app)
            }
        }
        return pinned + others
    }

    private static func keys(for name: String) -> Keys {
        var keys = Keys()
        guard !name.utf8.allSatisfy({ $0 < 128 }) else { return keys }
        let input = name as NSString
        guard let tokenizer = CFStringTokenizerCreate(
            nil, name as CFString, CFRange(location: 0, length: input.length),
            kCFStringTokenizerUnitWord | kCFStringTokenizerAttributeLatinTranscription,
            Locale(identifier: "zh_CN") as CFLocale) else {
            return syllableKeys(for: name)
        }
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let word = input.substring(with: NSRange(location: range.location, length: range.length))
            guard let reading = CFStringTokenizerCopyCurrentTokenAttribute(
                tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String, !reading.isEmpty else {
                let fallback = syllableKeys(for: word)
                keys.pinyin += fallback.pinyin
                keys.initials += fallback.initials
                continue
            }
            let latin = reading.folding(options: [.diacriticInsensitive, .widthInsensitive],
                                       locale: nil).lowercased()
            let compact = latin.filter { $0.isLetter || $0.isNumber }
            keys.pinyin += compact
            if word.utf8.allSatisfy({ $0 < 128 }) {
                keys.initials += compact
            } else {
                // Word readings distinguish 音乐 and 银行. Preserve syllable breaks
                // when the tokenizer returns a continuous transcription.
                let parts = compact.matches(of: #/(?:[zcs]h|[bpmfdtnlgkhjqxrzcsyw])?[aeiou]+(?:ng|[nr](?![aeiou]))?/#)
                if parts.count == word.count {
                    keys.initials += String(parts.compactMap { $0.output.first })
                } else {
                    keys.initials += syllableKeys(for: word).initials
                }
            }
        }
        return keys
    }

    private static func syllableKeys(for word: String) -> Keys {
        let latin = (word.applyingTransform(.mandarinToLatin, reverse: false) ?? word)
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
        let full = latin.filter { $0.isLetter || $0.isNumber }
        let initials = word.utf8.allSatisfy { $0 < 128 } ? full : String(latin.split(separator: " ").compactMap(\.first))
        return Keys(pinyin: full, initials: initials)
    }
}

enum StoreRegion: String, CaseIterable {
    case automatic, mainland = "CN", unitedStates = "US", hongKong = "HK", taiwan = "TW", japan = "JP"

    var title: String {
        switch self {
        case .automatic: "自动"
        case .mainland: "中国大陆"
        case .unitedStates: "美国"
        case .hongKong: "中国香港"
        case .taiwan: "中国台湾"
        case .japan: "日本"
        }
    }

    // Preserve the previous fallback when no storefront has been chosen.
    var countries: [String] {
        self == .automatic ? [Self.mainland.rawValue, Self.unitedStates.rawValue] : [rawValue]
    }
}

struct RecentStoreSearches: RawRepresentable, Equatable {
    private(set) var terms: [String] = []

    init(rawValue: String = "") {
        for part in rawValue.split(separator: "\n").prefix(8).reversed() {
            record(String(part))
        }
    }

    var rawValue: String { terms.joined(separator: "\n") }

    mutating func record(_ value: String) {
        let term = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !term.isEmpty, term.count <= 120 else { return }
        terms.removeAll { $0.caseInsensitiveCompare(term) == .orderedSame }
        terms.insert(term, at: 0)
        if terms.count > 8 { terms.removeLast() }
    }
}

struct StoreSearchResponse: Decodable {
    let results: [StoreSearchItem]?
}

struct StoreSearchItem: Decodable, Identifiable, Hashable {
    let trackId: Int64
    let trackName: String
    let bundleId: String
    let version: String?
    let artworkUrl100: String?
    let artistName: String?
    let sellerName: String?

    var id: Int64 { trackId }

    var developer: String {
        for value in [artistName, sellerName] {
            if let name = value?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                return name
            }
        }
        return "暂无开发者信息"
    }

    var artworkURL: URL? {
        guard let raw = artworkUrl100 else { return nil }
        return URL(string: raw.replacingOccurrences(of: "100x100bb", with: "180x180bb"))
            ?? URL(string: raw)
    }

    func installed(in apps: [InstalledApp]) -> InstalledApp? {
        apps.first { $0.trackID == trackId || $0.bundleID == bundleId }
    }
}
