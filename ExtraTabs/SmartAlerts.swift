import SwiftUI

/// Checks once a minute, even with the notch closed, and shows a short note under it.
@MainActor
final class SmartAlerts: ObservableObject {
    static let shared = SmartAlerts()
    static let key = "smartAlerts"

    @Published private(set) var current: SmartAlert?
    private var queue: [SmartAlert] = []
    private var policy = AlertPolicy()
    private var loop: Task<Void, Never>?
    private var hiding: Task<Void, Never>?

    func start() {
        guard loop == nil else { return }
        UserDefaults.standard.register(defaults: [Self.key: true])
        loop = Task { [weak self] in
            var last: StatsSnapshot?
            while !Task.isCancelled {
                if UserDefaults.standard.bool(forKey: Self.key) {
                    last = await self?.check(since: last)
                } else {
                    last = nil
                }
                try? await Task.sleep(for: .seconds(60), tolerance: .seconds(10))
            }
        }
    }

    private func check(since last: StatsSnapshot?) async -> StatsSnapshot? {
        guard let now = await XPCHelperClient.shared.readStats(), let snapshot = await XPCHelperClient.shared.readBattery() else { return nil }
        var sample = AlertPolicy.Sample(time: now.time, battery: snapshot.reading, devices: now.devices)
        let status = snapshot.status
        sample.shouldCharge = status?.mode == "topUp" || status?.activity.hasPrefix("Charging to") == true
        if let last { sample.apps = TaskStats.rows(from: last, to: now, apps: TaskMonitor.runningApps()).map { .init(id: $0.id, name: $0.name, watts: $0.watts) } }
        if let alert = policy.check(sample) { show(alert) }
        return now
    }

    func show(_ alert: SmartAlert) {
        // Several sessions can finish together, so each gets its turn.
        if current != nil { if current != alert, !queue.contains(alert), queue.count < 5 { queue.append(alert) }; return }
        withAnimation(.smooth) { current = alert }
        hiding?.cancel()
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self else { return }
            let next = self.queue.isEmpty ? nil : self.queue.removeFirst()
            withAnimation(.smooth) { self.current = nil }
            if let next { self.show(next) }
        }
    }

    func dismiss() {
        hiding?.cancel()
        queue = []
        withAnimation(.smooth) { current = nil }
    }
}

/// Clicking a session's alert goes straight to that session. Other alerts leave clicks to the notch.
private struct OpensSession: ViewModifier {
    let alert: SmartAlert

    func body(content: Content) -> some View {
        if case .session(_, let link) = alert.kind {
            content.onTapGesture { SessionAlerts.open(link); SmartAlerts.shared.dismiss() }
        } else {
            content
        }
    }
}

struct SmartAlertView: View {
    let alert: SmartAlert
    let notch: CGSize

    var body: some View {
        VStack(spacing: 2) {
            Color.clear.frame(width: max(notch.width - 20, 0), height: notch.height)
            HStack(spacing: 8) {
                if case .session = alert.kind, let app = Self.claude {
                    Image(nsImage: app).resizable().frame(width: 22, height: 22)
                } else {
                    Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(color).frame(width: 20)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(alert.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).frame(maxWidth: 300, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                    HStack(spacing: 4) {
                        if case .session(let needsYou, _) = alert.kind {
                            Image(systemName: needsYou ? "exclamationmark.circle.fill" : "checkmark.circle.fill").font(.system(size: 10)).foregroundStyle(needsYou ? .orange : .green)
                        }
                        Text(alert.detail).font(.system(size: 11)).foregroundStyle(.gray)
                    }
                }
            }
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.bottom, 10)
        }
        .fixedSize()
        .contentShape(Rectangle())
        .modifier(OpensSession(alert: alert))
        .accessibilityElement(children: .combine)
    }

    private static let claude = NSWorkspace.shared.urlForApplication(withBundleIdentifier: SessionAlerts.claude).map { NSWorkspace.shared.icon(forFile: $0.path) }

    private var icon: String {
        switch alert.kind {
        case .heat: "thermometer.high"
        case .charger: "powerplug.fill"
        case .app: "bolt.fill"
        case .session: "sparkles"
        }
    }

    private var color: Color { alert.kind == .heat ? Color(red: 1, green: 0.35, blue: 0.3) : .orange }
}
