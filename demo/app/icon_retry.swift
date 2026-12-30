import Foundation

// A network failure should delay an artwork lookup, not suppress it forever.
struct IconRetrySchedule: RawRepresentable, Equatable {
    struct Failure: Codable, Equatable {
        var attempts: Int
        var retryAfter: Date
    }

    private var failures: [String: Failure]

    init(rawValue: String = "") {
        failures = (try? JSONDecoder().decode([String: Failure].self, from: Data(rawValue.utf8))) ?? [:]
    }

    var rawValue: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(failures) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    func canRequest(_ id: String, now: Date = Date()) -> Bool {
        guard let failure = failures[id] else { return true }
        return now >= failure.retryAfter
    }

    mutating func recordFailure(_ id: String, now: Date = Date()) {
        let attempts = min(max(failures[id]?.attempts ?? 0, 0), 3) + 1
        let delays: [TimeInterval] = [60, 300, 1800, 86400]
        failures[id] = Failure(attempts: attempts, retryAfter: now.addingTimeInterval(delays[attempts - 1]))
    }

    mutating func recordSuccess(_ id: String) { failures.removeValue(forKey: id) }

    mutating func retain(_ ids: Set<String>) { failures = failures.filter { ids.contains($0.key) } }
}
