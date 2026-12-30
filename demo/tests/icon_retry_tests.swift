import Foundation

@main
struct IconRetryTests {
    static func main() {
        let start = Date(timeIntervalSince1970: 100_000)
        var schedule = IconRetrySchedule()
        precondition(schedule.canRequest("app", now: start))
        schedule.recordFailure("app", now: start)
        precondition(!schedule.canRequest("app", now: start.addingTimeInterval(59)))
        precondition(schedule.canRequest("app", now: start.addingTimeInterval(60)))
        schedule = IconRetrySchedule(rawValue: schedule.rawValue)
        precondition(!schedule.canRequest("app", now: start))
        schedule.recordFailure("app", now: start)
        precondition(!schedule.canRequest("app", now: start.addingTimeInterval(299)))
        precondition(schedule.canRequest("app", now: start.addingTimeInterval(300)))
        for _ in 0..<20 { schedule.recordFailure("app", now: start) }
        precondition(schedule.canRequest("app", now: start.addingTimeInterval(86400)))
        precondition(schedule.canRequest("another", now: start))
        schedule.recordSuccess("app")
        precondition(schedule.canRequest("app", now: start))
        schedule.recordFailure("removed", now: start)
        schedule.retain(["app"])
        precondition(schedule.canRequest("removed", now: start))
        precondition(IconRetrySchedule(rawValue: "invalid old data").canRequest("app", now: start))
        for count in [Int.max, -10] {
            let data = try! JSONSerialization.data(withJSONObject: ["app": ["attempts": count, "retryAfter": 0]])
            var restored = IconRetrySchedule(rawValue: String(decoding: data, as: UTF8.self))
            restored.recordFailure("app", now: start)
            precondition(restored.canRequest("app", now: start.addingTimeInterval(86400)))
        }
        print("Icon retry tests passed")
    }
}
