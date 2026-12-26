import SwiftUI

struct TaskManagerView: View {
    @ObservedObject private var monitor = TaskMonitor.shared
    @AppStorage("taskSortColumn") private var column = TaskColumn.cpu
    @AppStorage("taskSortDescending") private var descending = true

    private var sort: TaskSort { TaskSort(column: column, descending: descending) }

    var body: some View {
        let rows = Array(sort.apply(monitor.rows).prefix(40))
        VStack(spacing: 4) {
            summary
            HStack(spacing: 0) {
                heading("App", .name).frame(maxWidth: .infinity, alignment: .leading)
                heading("CPU", .cpu).frame(width: TaskLayout.cpu, alignment: .trailing)
                heading("RAM", .memory).frame(width: TaskLayout.memory, alignment: .trailing)
                heading("Power", .power).frame(width: TaskLayout.power, alignment: .trailing)
            }
            .padding(.horizontal, 6)

            if rows.isEmpty {
                Text(monitor.failed ? "Couldn't read app stats" : "Reading…")
                    .font(.system(size: 11))
                    .foregroundStyle(.gray)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { TaskRowView(row: $0, sorted: column, icon: $0.appPID.flatMap(monitor.icon)) }
                    }
                    .padding(.bottom, 10)
                }
                .scrollIndicators(.never)
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 12)
                    }
                }
            }
        }
        .padding(.top, 8)
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop() }
    }

    private var summary: some View {
        HStack(spacing: 12) {
            if let totals = monitor.totals {
                total("cpu", TaskStats.percent(totals.cpu), "Processor in use")
                total("memorychip", "\(TaskStats.memory(totals.memoryUsed)) of \(totals.memoryTotal / 1_073_741_824)", "Memory in use")
                if let watts = totals.watts { total("bolt.fill", String(format: "%.1f W", watts), "Power the whole Mac is using") }
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 11, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(.white)
        .lineLimit(1)
        .frame(height: 16)
        .padding(.horizontal, 6)
    }

    private func total(_ icon: String, _ value: String, _ help: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10)).foregroundStyle(.gray)
            Text(value)
        }
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(help): \(value)")
    }

    private func heading(_ title: String, _ target: TaskColumn) -> some View {
        let selected = column == target
        return Button {
            var next = sort
            next.select(target)
            withAnimation(.smooth(duration: 0.25)) {
                column = next.column
                descending = next.descending
            }
        } label: {
            HStack(spacing: 2) {
                Text(title)
                if selected { Image(systemName: descending ? "chevron.down" : "chevron.up").font(.system(size: 7, weight: .bold)) }
            }
            .font(.system(size: 10, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? .white : .gray)
            .frame(height: 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sort by \(title)")
        .accessibilityValue(selected ? (descending ? "descending" : "ascending") : "")
    }
}

private enum TaskLayout {
    static let cpu: CGFloat = 46
    static let memory: CGFloat = 56
    static let power: CGFloat = 52
}

private struct TaskRowView: View {
    let row: TaskRow
    let sorted: TaskColumn
    let icon: NSImage?
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                if let icon {
                    Image(nsImage: icon).resizable().frame(width: 14, height: 14)
                } else {
                    Image(systemName: "gearshape.fill").font(.system(size: 9)).foregroundStyle(.gray).frame(width: 14, height: 14)
                }
                Text(row.name).foregroundStyle(.white).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            value(TaskStats.percent(row.cpu), .cpu, TaskLayout.cpu)
            value(TaskStats.memory(row.memory), .memory, TaskLayout.memory)
            value(TaskStats.watts(row.watts), .power, TaskLayout.power)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 6)
        .frame(height: 19)
        .background(.white.opacity(hovering ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 5))
        .onHover { hovering = $0 }
        .help(row.name)
        .accessibilityElement(children: .combine)
    }

    private func value(_ text: String, _ column: TaskColumn, _ width: CGFloat) -> some View {
        Text(text)
            .monospacedDigit()
            .foregroundStyle(sorted == column ? .white : .gray)
            .lineLimit(1)
            .frame(width: width, alignment: .trailing)
    }
}
