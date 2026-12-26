import Foundation
import SQLite3

enum AIReader {
    private static let home = FileManager.default.homeDirectoryForCurrentUser
    private static let lock = NSLock()
    private static let usage = AIUsageLog(root: home.appendingPathComponent(".claude/projects"),
                                          cache: home.appendingPathComponent("Library/Caches/local.boringnotch.sound/ai-usage.plist"))

    static func read(includeUsage: Bool) -> AISnapshot {
        lock.lock()
        defer { lock.unlock() }
        let chatGPT = chatGPTTasks()
        return AISnapshot(tasks: claudeTasks() + chatGPT.tasks, claudeDays: includeUsage ? usage.tokensPerDay() : nil, chatGPTWeekTokens: chatGPT.tokens)
    }

    /// Running Claude sessions, under the same IDs as the full list. Cheap enough to call every few seconds.
    static func sessions() -> [AISnapshot.Item] {
        liveSessions().map { session in
            var item = session.item
            item.id = session.host ?? item.id
            return item
        }
    }

    private static var records: [String: (modified: Date, item: AISnapshot.Item?)] = [:]

    /// Every session in the Claude app that isn't archived, plus any running in a terminal.
    private static func claudeTasks() -> [AISnapshot.Item] {
        let live = liveSessions()
        let root = home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys)
        var kept: [String: (modified: Date, item: AISnapshot.Item?)] = [:]
        while let file = files?.nextObject() as? URL {
            // Sessions sit in account/organization folders. Anything deeper is a backup copy.
            if files?.level == 3 { files?.skipDescendants() }
            guard file.pathExtension == "json", file.lastPathComponent.hasPrefix("local_"),
                  let modified = (try? file.resourceValues(forKeys: Set(keys)))?.contentModificationDate else { continue }
            // These files are large, so only read the ones that changed.
            if let old = records[file.path], old.modified == modified {
                kept[file.path] = old
            } else {
                kept[file.path] = (modified, autoreleasepool { claudeRecord(file) })
            }
        }
        records = kept
        var tasks = kept.values.compactMap(\.item)
        for index in tasks.indices { tasks[index].status = live.first { $0.host == tasks[index].id }?.status ?? "idle" }
        return tasks + live.filter { $0.host == nil }.map(\.item)
    }

    private static func claudeRecord(_ file: URL) -> AISnapshot.Item? {
        guard let data = try? Data(contentsOf: file), let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              record["isArchived"] as? Bool != true, let id = record["sessionId"] as? String else { return nil }
        func time(_ key: String) -> Double { (record[key] as? NSNumber)?.doubleValue ?? 0 }
        let used = max(time("lastFocusedAt"), time("latestUserFrameAt"))
        let project = projectName(record["cwd"] as? String)
        return .init(id: id, app: "claude", name: record["title"] as? String ?? project ?? "Untitled session", status: "idle", project: project,
                     since: Date(timeIntervalSince1970: (used > 0 ? used : time("lastActivityAt")) / 1000), link: "claude://claude.ai/epitaxy/\(id)")
    }

    /// Claude writes one small status file for each running session.
    private static func liveSessions() -> [(host: String?, status: String, item: AISnapshot.Item)] {
        let folder = home.appendingPathComponent(".claude/sessions")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { file in
            guard let data = try? Data(contentsOf: file), let session = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pid = (session["pid"] as? NSNumber)?.int32Value, kill(pid, 0) == 0,
                  let id = session["sessionId"] as? String else { return nil }
            let since = ((session["statusUpdatedAt"] ?? session["startedAt"]) as? NSNumber)?.doubleValue ?? 0
            let project = projectName(session["cwd"] as? String), status = session["status"] as? String ?? "idle"
            return (session["hostSessionId"] as? String, status,
                    .init(id: "claude-\(id)", app: "claude", name: session["name"] as? String ?? project ?? "Terminal session",
                          status: status, project: project, since: Date(timeIntervalSince1970: since / 1000), link: nil))
        }
    }

    /// The folder's name, or nil for the hidden scratch folders used when no folder was picked.
    private static func projectName(_ path: String?) -> String? {
        guard var path, !path.isEmpty, path != home.path, !path.contains("/Claude/scratch-workspaces/") else { return nil }
        // A worktree is a working copy of a project, so file it under that project.
        if let copy = path.range(of: "/.claude/worktrees/") { path = String(path[..<copy.lowerBound]) }
        return (path as NSString).lastPathComponent
    }

    private static func chatGPTTasksWithoutProject() -> Set<String> {
        guard let data = try? Data(contentsOf: home.appendingPathComponent(".codex/.codex-global-state.json")),
              let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return Set(state["projectless-thread-ids"] as? [String] ?? [])
    }

    /// ChatGPT keeps its coding tasks in a small database. Regular chats are encrypted.
    private static func chatGPTTasks() -> (tasks: [AISnapshot.Item], tokens: Int) {
        let folder = home.appendingPathComponent(".codex")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        guard let file = files.filter({ $0.lastPathComponent.hasPrefix("state_") && $0.pathExtension == "sqlite" })
            .max(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) else { return ([], 0) }
        var database: OpaquePointer?, statement: OpaquePointer?
        defer { sqlite3_finalize(statement); sqlite3_close(database) }
        let query = "SELECT id, COALESCE(NULLIF(name, ''), title), tokens_used, updated_at, source, cwd FROM threads WHERE archived = 0 ORDER BY updated_at DESC LIMIT 500"
        guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else { return ([], 0) }
        let weekAgo = Date(timeIntervalSinceNow: -7 * 86_400), noProject = chatGPTTasksWithoutProject()
        var tasks: [AISnapshot.Item] = [], tokens = 0
        while sqlite3_step(statement) == SQLITE_ROW {
            func text(_ column: Int32) -> String { sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "" }
            let updated = Date(timeIntervalSince1970: Double(sqlite3_column_int64(statement, 3)))
            if updated > weekAgo { tokens += Int(sqlite3_column_int64(statement, 2)) }
            // Helper tasks started by another task count toward usage but aren't listed.
            if text(4).hasPrefix("{") { continue }
            // The database has no live status, so a change in the last minute means it's working.
            tasks.append(.init(id: "chatgpt-\(text(0))", app: "chatgpt", name: String(text(1).prefix(120)),
                               status: updated.timeIntervalSinceNow > -60 ? "busy" : "idle",
                               project: noProject.contains(text(0)) ? nil : projectName(text(5)), since: updated, link: nil))
        }
        return (tasks, tokens)
    }
}
