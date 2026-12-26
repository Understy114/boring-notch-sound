import Foundation

func aiStatsTests() {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ai-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let logs = folder.appendingPathComponent("projects/a"), cache = folder.appendingPathComponent("cache.plist")
    try! FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
    let now = Date(), stamp = ISO8601DateFormatter()
    stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    func line(_ id: String, _ output: Int, daysAgo: Double = 0) -> String {
        "{\"type\":\"assistant\",\"timestamp\":\"\(stamp.string(from: now - daysAgo * 86_400))\",\"message\":{\"id\":\"\(id)\",\"usage\":{\"input_tokens\":1,\"cache_creation_input_tokens\":2,\"cache_read_input_tokens\":999,\"output_tokens\":\(output)}}}\n"
    }
    func write(_ name: String, _ text: String) { try! Data(text.utf8).write(to: logs.appendingPathComponent(name)) }
    func total(_ log: AIUsageLog) -> Int { log.tokensPerDay(now: now).values.reduce(0, +) }

    let user = "{\"type\":\"user\",\"text\":\"\\\"usage\\\" \\\"assistant\\\"\"}\n"
    let first = line("m1", 10) + line("m1", 10) + user + line("old", 500, daysAgo: 9)
    write("one.jsonl", first)
    write("fork.jsonl", line("m1", 10))
    let log = AIUsageLog(root: folder.appendingPathComponent("projects"), cache: cache)
    check(total(log) == 13, "repeated, copied, old and user lines aren't counted")
    let partial = line("m2", 20)
    write("one.jsonl", first + partial.dropLast(30))
    check(total(log) == 13, "a half-written line waits")
    write("one.jsonl", first + partial)
    check(total(log) == 36, "new lines are added once complete")
    check(total(AIUsageLog(root: folder.appendingPathComponent("projects"), cache: cache)) == 36, "counts survive a restart")

    func item(_ id: String, _ project: String?, _ ago: Double) -> AISnapshot.Item {
        .init(id: id, app: "claude", name: "", status: "idle", project: project, since: now - ago, link: nil)
    }
    let projects = AIStats.projects([item("1", "game", 500), item("2", nil, 100), item("3", "site", 50), item("4", "game", 5)])
    check(projects.map(\.name) == ["game", "site", "No project"], "the project used last comes first")
    check(projects[0].tasks.map(\.id) == ["4", "1"], "the session used last comes first in its project")
    check(projects.flatMap(\.tasks).count == 4, "no session is dropped")
    check(AITaskState("something new") == .idle, "unknown status is treated as idle")
    let week = AIStats.week(log.tokensPerDay(now: now), now: now)
    check(week.count == 7 && week.last?.tokens == 36 && week.last?.name == "Today" && week.first?.tokens == 0, "week ends today with empty days as zero")
    check([950, 12_400, 2_856_752].map(AIStats.tokens) == ["950", "12K", "2.9M"], "token units")
    check(AIStats.age(now - 7200, now: now) == "2h" && AIStats.age(now + 5, now: now) == "now", "ages")
}
