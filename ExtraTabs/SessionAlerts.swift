import AppKit

/// Watches the status of running Claude sessions, even with the notch closed. It reads their status files, never the chats.
@MainActor
final class SessionAlerts {
    static let shared = SessionAlerts()
    static let key = "sessionAlerts"
    static let claude = "com.anthropic.claudefordesktop"

    private var policy = SessionPolicy()
    private var loop: Task<Void, Never>?

    func start() {
        guard loop == nil else { return }
        UserDefaults.standard.register(defaults: [Self.key: true])
        loop = Task { [weak self] in
            while !Task.isCancelled {
                if UserDefaults.standard.bool(forKey: Self.key) { await self?.check() } else { self?.policy = SessionPolicy() }
                try? await Task.sleep(for: .seconds(3), tolerance: .seconds(1))
            }
        }
    }

    private func check() async {
        guard let live = await XPCHelperClient.shared.readSessions() else { return }
        let events = policy.check(live.map { ($0.id, AITaskState($0.status), $0.since.timeIntervalSince1970) }, now: Date().timeIntervalSince1970)
        guard !events.isEmpty else { return }
        // Titles and links come from the full list, which is only read when there is something to say.
        let all = await XPCHelperClient.shared.readAI(includeUsage: false)?.tasks.filter { $0.app == "claude" } ?? []
        let watching = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.claude ? all.max { $0.since < $1.since }?.id : nil
        for event in events where event.id != watching {
            guard let session = all.first(where: { $0.id == event.id }) ?? live.first(where: { $0.id == event.id }) else { continue }
            SmartAlerts.shared.show(.init(kind: .session(needsYou: event.needsYou, link: session.link), title: session.name,
                                          detail: event.needsYou ? "Needs your answer" : "Finished after \(SessionPolicy.duration(event.worked))"))
        }
    }

    static func open(_ link: String?) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: claude) else { return }
        if let url = link.flatMap(URL.init) {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}
