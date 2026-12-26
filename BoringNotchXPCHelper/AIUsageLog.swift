import Foundation

/// Adds up tokens from Claude Code's session logs, reading only what was added since last time.
final class AIUsageLog {
    private struct State: Codable {
        var offsets: [String: Int] = [:]
        /// day -> reply ID -> tokens. Logs repeat replies, and forked sessions copy them.
        var days: [String: [Int: Int]] = [:]
    }

    private let root: URL
    private let cache: URL
    private var state: State
    private let dayFormat: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return format
    }()
    private let timeFormat: ISO8601DateFormatter = {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format
    }()

    init(root: URL, cache: URL) {
        self.root = root
        self.cache = cache
        state = (try? PropertyListDecoder().decode(State.self, from: Data(contentsOf: cache))) ?? State()
    }

    func tokensPerDay(now: Date = Date()) -> [String: Int] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: now))!
        let firstDay = dayFormat.string(from: cutoff)
        var changed = false
        var found: Set<String> = []
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys)
        while let file = files?.nextObject() as? URL {
            guard file.pathExtension == "jsonl", let values = try? file.resourceValues(forKeys: Set(keys)),
                  let modified = values.contentModificationDate, modified >= cutoff, let size = values.fileSize else { continue }
            found.insert(file.path)
            let start = state.offsets[file.path] ?? 0
            guard size != start else { continue }
            let end = read(file, from: size < start ? 0 : start, firstDay: firstDay)
            if end != start { state.offsets[file.path] = end; changed = true }
        }
        state.offsets = state.offsets.filter { found.contains($0.key) }
        state.days = state.days.filter { $0.key >= firstDay }
        if changed { save() }
        return state.days.mapValues { $0.values.reduce(0, +) }
    }

    /// Returns where the last complete line ended.
    private func read(_ file: URL, from start: Int, firstDay: String) -> Int {
        guard let data = try? Data(contentsOf: file, options: .alwaysMapped) else { return start }
        return data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return start }
            var position = start
            while position < bytes.count, let newline = memchr(base + position, 10, bytes.count - position) {
                let end = base.distance(to: UnsafeRawPointer(newline))
                let line = UnsafeRawBufferPointer(start: base + position, count: end - position)
                if Self.contains(line, "\"usage\""), Self.contains(line, "\"assistant\"") {
                    autoreleasepool { count(Data(line), firstDay) }
                }
                position = end + 1
            }
            return position
        }
    }

    private static func contains(_ line: UnsafeRawBufferPointer, _ text: StaticString) -> Bool {
        memmem(line.baseAddress!, line.count, text.utf8Start, text.utf8CodeUnitCount) != nil
    }

    private func count(_ line: Data, _ firstDay: String) {
        guard let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any], record["type"] as? String == "assistant",
              let message = record["message"] as? [String: Any], let usage = message["usage"] as? [String: Any],
              let id = message["id"] as? String, let time = (record["timestamp"] as? String).flatMap(timeFormat.date) else { return }
        let day = dayFormat.string(from: time)
        guard day >= firstDay else { return }
        // Re-read context is left out: it is cheap, and would swamp the new work.
        let tokens = ["input_tokens", "output_tokens", "cache_creation_input_tokens"].reduce(0) { $0 + ((usage[$1] as? NSNumber)?.intValue ?? 0) }
        let key = Self.hash(id)
        state.days[day, default: [:]][key] = max(tokens, state.days[day]?[key] ?? 0)
    }

    /// Stable between launches, unlike Swift's own hashing.
    private static func hash(_ text: String) -> Int {
        Int(bitPattern: UInt(text.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }))
    }

    private func save() {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(state).write(to: cache, options: .atomic)
    }
}
