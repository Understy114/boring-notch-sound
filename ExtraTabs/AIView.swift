import AppKit
import SwiftUI

/// Reads the AI apps' status only while the AI tab is open.
@MainActor
final class AIMonitor: ObservableObject {
    static let shared = AIMonitor()

    @Published private(set) var projects: [AIStats.Project] = []
    @Published private(set) var week: [AIStats.Day] = AIStats.week([:])
    @Published private(set) var chatGPTTokens = 0
    @Published private(set) var loaded = false
    @Published private(set) var usageLoaded = false
    @Published private(set) var failed = false

    private var loop: Task<Void, Never>?

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            var turn = 0
            while !Task.isCancelled {
                // Status first so the list appears at once, then usage every 15 seconds.
                let snapshot = await XPCHelperClient.shared.readAI(includeUsage: turn % 5 == 1)
                guard !Task.isCancelled, let self else { return }
                self.show(snapshot)
                try? await Task.sleep(for: .seconds(turn == 0 ? 0.05 : 3))
                turn += 1
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    private func show(_ snapshot: AISnapshot?) {
        failed = snapshot == nil
        guard let snapshot else { return }
        projects = AIStats.projects(snapshot.tasks)
        chatGPTTokens = snapshot.chatGPTWeekTokens
        loaded = true
        if let days = snapshot.claudeDays {
            week = AIStats.week(days)
            usageLoaded = true
        }
    }
}

struct AIView: View {
    @ObservedObject private var monitor = AIMonitor.shared
    @AppStorage("aiCollapsedProjects") private var collapsed = ""
    @AppStorage(SessionAlerts.key) private var alerts = true

    private var collapsedIDs: Set<String> { Set(collapsed.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)) }

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            taskList.frame(maxWidth: .infinity)
            usage.frame(maxWidth: .infinity)
        }
        .padding(.top, 8)
        .explanationBubbles()
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop() }
    }

    private var taskList: some View {
        let tasks = monitor.projects.flatMap(\.tasks)
        let working = tasks.filter { AITaskState($0.status) == .working }.count
        let hidden = collapsedIDs
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                HStack(spacing: 3) {
                    Text("Sessions").foregroundStyle(.white)
                    Button { alerts.toggle() } label: {
                        Image(systemName: alerts ? "bell.fill" : "bell.slash").font(.system(size: 9)).foregroundStyle(alerts ? .white : .gray).frame(width: 18, height: 16).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(alerts ? "Session alerts on" : "Session alerts off")
                    QuestionMark("With the bell on, the notch tells you when a Claude session finishes or needs you. Click that note to go to the session.")
                }
                Spacer()
                if monitor.loaded { Text("\(working) working, \(tasks.count) active").foregroundStyle(.gray).monospacedDigit() }
            }
            .font(.system(size: 11, weight: .semibold))
            .frame(height: 16)
            .padding(.horizontal, 6)

            if tasks.isEmpty {
                Text(monitor.failed ? "Couldn't read your AI apps" : monitor.loaded ? "No active sessions" : "Reading…")
                    .font(.system(size: 11))
                    .foregroundStyle(.gray)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(monitor.projects) { project in
                            // "No project" has an empty ID, which can't be stored in the list.
                            let key = project.id.isEmpty ? "/" : project.id
                            AIProjectHeader(project: project, open: !hidden.contains(key)) {
                                withAnimation(.smooth(duration: 0.25)) { collapsed = hidden.symmetricDifference([key]).sorted().joined(separator: "\n") }
                            }
                            if !hidden.contains(key) { ForEach(project.tasks, id: \.id) { AITaskRow(task: $0) } }
                        }
                    }
                        .padding(.bottom, 10)
                }
                .scrollIndicators(.never)
                .animation(.smooth(duration: 0.25), value: monitor.projects)
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 12)
                    }
                }
            }
        }
    }

    private var usage: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("Claude Code").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                Text(monitor.usageLoaded ? "\(AIStats.tokens(monitor.week.map(\.tokens).reduce(0, +))) tokens in 7 days" : "Counting…")
                    .font(.system(size: 11)).foregroundStyle(.gray).monospacedDigit()
            }
            .frame(height: 16)
            .help("New tokens in Claude Code. Re-read context and regular Claude chats aren't counted.")

            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(monitor.usageLoaded ? AIStats.tokens(monitor.week.last?.tokens ?? 0) : "–")
                        .font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
                    Text("today").font(.system(size: 11)).foregroundStyle(.gray)
                }
                .fixedSize()
                WeekBars(days: monitor.week)
            }
            .frame(maxHeight: .infinity)

            HStack {
                Text("ChatGPT tasks").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                Text(monitor.chatGPTTokens > 0 ? "\(AIStats.tokens(monitor.chatGPTTokens)) tokens" : "None in 7 days")
                    .font(.system(size: 11)).foregroundStyle(.gray).monospacedDigit()
            }
            .help("ChatGPT coding tasks used in the last 7 days. Regular chats can't be read.")
        }
    }
}

private struct WeekBars: View {
    let days: [AIStats.Day]
    @State private var hovered: String?

    var body: some View {
        let top = max(days.map(\.tokens).max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(days) { day in
                VStack(spacing: 2) {
                    GeometryReader { space in
                        UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                            .fill(Color.effectiveAccent.opacity(hovered == nil || hovered == day.id ? 1 : 0.45))
                            .frame(width: 14, height: day.tokens == 0 ? 1 : max(3, space.size.height * CGFloat(day.tokens) / CGFloat(top)))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    }
                    Text(day.letter).font(.system(size: 9)).foregroundStyle(day.id == days.last?.id ? .white : .gray)
                }
                .contentShape(Rectangle())
                .onHover { hovered = $0 ? day.id : (hovered == day.id ? nil : hovered) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(day.name): \(AIStats.tokens(day.tokens)) tokens")
            }
        }
        .padding(.top, 12)
        .overlay(alignment: .topTrailing) {
            if let day = days.first(where: { $0.id == hovered }) {
                Text("\(day.name) \(AIStats.tokens(day.tokens))").font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(.white)
            }
        }
    }
}

private struct AIProjectHeader: View {
    let project: AIStats.Project
    let open: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 14)
                Text(project.name).lineLimit(1)
                Spacer(minLength: 6)
                Text("\(project.tasks.count)").monospacedDigit()
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.gray)
            .padding(.horizontal, 6)
            .frame(height: 21)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(project.name), \(project.tasks.count) sessions")
        .accessibilityValue(open ? "expanded" : "collapsed")
    }
}

private struct AITaskRow: View {
    let task: AISnapshot.Item
    @State private var hovering = false

    private static let apps: [String: (url: URL, icon: NSImage)] = ["claude": "com.anthropic.claudefordesktop", "chatgpt": "com.openai.codex"]
        .compactMapValues { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { ($0, NSWorkspace.shared.icon(forFile: $0.path)) }
        }

    var body: some View {
        let state = AITaskState(task.status)
        Button {
            guard let app = Self.apps[task.app] else { return }
            if let link = task.link.flatMap(URL.init) {
                NSWorkspace.shared.open([link], withApplicationAt: app.url, configuration: NSWorkspace.OpenConfiguration())
            } else {
                NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
            }
        } label: {
            HStack(spacing: 6) {
                if let app = Self.apps[task.app] {
                    Image(nsImage: app.icon).resizable().frame(width: 14, height: 14)
                }
                Text(task.name).foregroundStyle(.white).lineLimit(1)
                Spacer(minLength: 6)
                switch state {
                case .working: Label("Working", systemImage: "circle.fill").foregroundStyle(.green)
                case .waiting: Label("Needs you", systemImage: "exclamationmark.circle.fill").foregroundStyle(.orange)
                case .idle: Text(AIStats.age(task.since)).foregroundStyle(.gray)
                }
            }
            .labelStyle(StatusLabelStyle())
            .font(.system(size: 11))
            .monospacedDigit()
            .padding(.horizontal, 6)
            .frame(height: 21)
            .background(.white.opacity(hovering ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(task.name)
    }
}

private struct StatusLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 7))
            configuration.title
        }
        .fixedSize()
    }
}
