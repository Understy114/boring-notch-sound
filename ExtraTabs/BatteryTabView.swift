import SwiftUI

struct BatteryTabView: View {
    private enum Page: String, CaseIterable { case apps = "Apps", power = "Power", options = "Options", schedule = "Schedule" }

    @ObservedObject private var battery = BatteryManager.shared
    @AppStorage("batteryPage") private var page = Page.power
    @State private var limit = 80.0
    @State private var dragging = false
    @State private var lastDragged = Date.distantPast

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            controls.frame(maxWidth: .infinity)
            VStack(spacing: 6) {
                HStack(spacing: 14) {
                    ForEach(Page.allCases, id: \.self) { item in
                        Button(item.rawValue) { withAnimation(.smooth(duration: 0.2)) { page = item } }
                            .foregroundStyle(page == item ? .white : .gray)
                            .accessibilityAddTraits(page == item ? .isSelected : [])
                    }
                    Spacer(minLength: 0)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .frame(height: 16)
                switch page {
                case .apps: AppsPage()
                case .power: PowerPage(reading: battery.reading, limit: battery.limit)
                case .options: OptionsPage(battery: battery)
                case .schedule: SchedulePage(battery: battery)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.top, 8)
        .explanationBubbles()
        .onAppear { limit = Double(battery.limit); battery.start() }
        .onDisappear { battery.stop() }
        .onChange(of: battery.limit) { _, new in if !dragging { limit = Double(new) } }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(battery.reading.map { "\($0.level)%" } ?? "–").font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
                Text(activity).font(.system(size: 11)).foregroundStyle(problem ? .orange : .gray).lineLimit(2)
            }
            .monospacedDigit()
            .frame(height: 30)

            VStack(spacing: 4) {
                HStack {
                    Text("Charge limit").foregroundStyle(.gray)
                    QuestionMark("Charging stops at this level. A lower limit helps the battery last more years.")
                    Spacer()
                    Text("\(Int(limit))%").foregroundStyle(.white).monospacedDigit()
                }
                .font(.system(size: 11, weight: .medium))
                CustomSlider(value: $limit, range: 20...100, color: .white, dragging: $dragging, lastDragged: $lastDragged) { value in
                    limit = value.rounded()
                    battery.setLimit(Int(value.rounded()))
                }
                .frame(height: 12)
                .disabled(!battery.helperRunning)
                .opacity(battery.helperRunning || !battery.loaded ? 1 : 0.4)
                .accessibilityLabel("Charge limit")
                .accessibilityValue("\(Int(limit)) percent")
                .accessibilityAdjustableAction { direction in
                    battery.setLimit(min(max(battery.limit + (direction == .increment ? 5 : -5), 20), 100))
                }
            }

            if battery.loaded, !battery.helperRunning {
                Button(battery.settingUp ? "Setting up…" : "Set up battery control") { battery.setUp() }
                    .buttonStyle(BatteryPill(active: BatteryManager.supported && !battery.settingUp))
                    .disabled(battery.settingUp || !BatteryManager.supported)
                    .overlay(alignment: .trailing) {
                        QuestionMark("Installs a small background helper that controls charging. It asks for your Mac's password once.", color: BatteryManager.supported && !battery.settingUp ? .black : .gray).padding(.trailing, 5)
                    }
            } else { HStack(spacing: 6) {
                action("Top up", .topUp, "topUp", "Charges to 100% once, for a long day out. Your limit returns after you unplug.")
                action("Drain", .discharge, "discharge", "Runs on the battery, even while plugged in, until it's down to your limit.")
                action("Calibrate", .calibrate, "calibrate", "Charges to 100%, drains to 15%, then refills, so the percentage reads right. Takes several hours.")
            } }

            HStack(spacing: 16) {
                Fact("Battery in", battery.reading.map { watts($0.powerIn) } ?? "–", "Power coming in from the adapter. Your Mac uses what it needs first and the rest charges the battery.")
                Fact("Battery out", battery.reading.map { watts($0.powerOut) } ?? "–", "Power going out to your Mac, from the battery and the adapter together. The Power page shows how much each one gives.")
            }
            .padding(.top, 2)
        }
    }

    private var problem: Bool { battery.loaded && (!battery.helperRunning || battery.saveFailed) }

    private var activity: String {
        guard battery.loaded else { return "" }
        if !battery.helperRunning {
            if !BatteryManager.supported { return "Charge control needs macOS 26" }
            return battery.setupProblem ?? (battery.settingUp ? "Enter your password when asked" : "One-time setup needed")
        }
        if battery.saveFailed { return "Couldn't save that change" }
        if battery.status?.accepted == false { return "Waiting for macOS, can take a few minutes" }
        return battery.status?.activity ?? ""
    }

    private func action(_ title: String, _ action: BatteryConfig.Action, _ mode: String, _ help: String) -> some View {
        let running = battery.helperRunning && battery.status?.mode == mode
        return Button { battery.run(running ? .cancel : action) } label: { Text(running ? "Stop" : title).padding(.trailing, 14) }
            .buttonStyle(BatteryPill(active: running))
            .overlay(alignment: .trailing) { QuestionMark(help, color: running ? .black : .gray).padding(.trailing, 5) }
    }
}

// MARK: - Explanations

private struct Explanation: PreferenceKey {
    struct Bubble: Equatable { let text: String; let mark: Anchor<CGRect> }
    static let defaultValue: Bubble? = nil
    static func reduce(value: inout Bubble?, nextValue: () -> Bubble?) { value = value ?? nextValue() }
}

/// A small "?" that expands into an explanation while the pointer is on it. A popover or a system
/// tooltip would be its own window, and a popover takes the pointer off the notch and closes it.
struct QuestionMark: View {
    let text: String
    let color: Color
    @State private var open = false

    init(_ text: String, color: Color = .gray) { self.text = text; self.color = color }

    var body: some View {
        Image(systemName: open ? "questionmark.circle.fill" : "questionmark.circle")
            .font(.system(size: 10))
            .foregroundStyle(color)
            .frame(width: 14, height: 14)
            .contentShape(Rectangle())
            .onHover { open = $0 }
            .onTapGesture { open = true } // Some marks sit on a button, and a click here must not press it.
            .anchorPreference(key: Explanation.self, value: .bounds) { open ? .init(text: text, mark: $0) : nil }
            .accessibilityLabel(text)
    }
}

private struct ExplanationBubbles: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(Explanation.self) { shown in
            GeometryReader { space in
                ZStack {
                    if let shown {
                        let mark = space[shown.mark]
                        BubblePlacement(mark: mark) {
                            Text(shown.text)
                                .font(.system(size: 11))
                                .foregroundStyle(.white)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(Color(white: 0.17), in: RoundedRectangle(cornerRadius: 10))
                                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.12)) }
                        }
                        .id(shown.text)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.05, anchor: .init(x: mark.midX / space.size.width, y: mark.midY / space.size.height)).combined(with: .opacity))
                    }
                }
                .animation(.smooth(duration: 0.18), value: shown?.text)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Puts the bubble under its mark, or above it in the lower half, and keeps it inside the notch.
private struct BubblePlacement: Layout {
    let mark: CGRect

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let bubble = subviews.first else { return }
        let size = bubble.sizeThatFits(.init(width: 230, height: nil))
        let x = min(max(mark.midX - size.width / 2, 0), bounds.width - size.width)
        let y = mark.midY < bounds.height / 2 ? mark.maxY + 3 : mark.minY - 3 - size.height
        bubble.place(at: .init(x: bounds.minX + x, y: bounds.minY + y), proposal: .init(size))
    }
}

extension View {
    func explanationBubbles() -> some View { modifier(ExplanationBubbles()) }
}

private struct BatteryPill: ButtonStyle {
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(active ? .black : .white)
            .frame(maxWidth: .infinity)
            .frame(height: 24)
            .background(active ? Color.white : Color(nsColor: .secondarySystemFill), in: Capsule())
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct FadingScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(.vertical) { content.padding(.bottom, 10) }
            .scrollIndicators(.never)
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 12)
                }
            }
    }
}

/// A named reading with its explanation.
private struct Fact: View {
    let name: String, value: String, help: String, color: Color

    init(_ name: String, _ value: String, _ help: String, color: Color = .white) { self.name = name; self.value = value; self.help = help; self.color = color }

    var body: some View {
        HStack(spacing: 3) {
            Text(name).foregroundStyle(.gray)
            QuestionMark(help)
            Spacer(minLength: 4)
            Text(value).foregroundStyle(color).monospacedDigit()
        }
        .font(.system(size: 11))
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Apps

/// Apps ranked by how much power they are using, from the same readings as the Home page's task manager.
private struct AppsPage: View {
    @ObservedObject private var monitor = TaskMonitor.shared

    var body: some View {
        let rows = Array(TaskSort(column: .power, descending: true).apply(monitor.rows.filter { $0.watts >= 0.005 }).prefix(30))
        VStack(spacing: 2) {
            HStack(spacing: 3) {
                let apps = monitor.rows.reduce(0) { $0 + $1.watts }, device = monitor.totals?.devices.first
                Text("Apps ") + Text(watts(apps)).foregroundStyle(.white)
                if let total = monitor.totals?.watts {
                    Text(device.map { " ·  \($0), screen, system " } ?? " ·  Screen and system ") + Text(watts(total - apps)).foregroundStyle(.white)
                }
                QuestionMark("The two numbers add up to everything your Mac is using. Apps count processor and graphics power, which is an estimate. The rest is the screen, Wi-Fi, memory and macOS"
                    + (device.map { ", plus charging your \($0)." } ?? "."))
                Spacer(minLength: 0)
            }
            .font(.system(size: 10))
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(.gray)
            .frame(height: 14)
            if rows.isEmpty {
                Text(monitor.failed ? "Couldn't read app stats" : "Reading…")
                    .font(.system(size: 11)).foregroundStyle(.gray).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                FadingScroll {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            entry(index + 1, row, share: row.watts / max(rows[0].watts, 0.001))
                        }
                    }
                }
            }
        }
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop() }
    }

    private func entry(_ rank: Int, _ row: TaskRow, share: Double) -> some View {
        HStack(spacing: 6) {
            Text("\(rank)").foregroundStyle(.gray).frame(width: 14, alignment: .trailing)
            if let icon = row.appPID.flatMap(monitor.icon) {
                Image(nsImage: icon).resizable().frame(width: 14, height: 14)
            } else {
                Image(systemName: "gearshape.fill").font(.system(size: 9)).foregroundStyle(.gray).frame(width: 14, height: 14)
            }
            Text(row.name).foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
            Capsule().fill(.white.opacity(0.1))
                .frame(width: 56, height: 4)
                .overlay(alignment: .leading) { Capsule().fill(LiquidBattery.batteryColor).frame(width: max(56 * share, 2)) }
            Text(TaskStats.watts(row.watts)).foregroundStyle(.white).frame(width: 46, alignment: .trailing)
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .lineLimit(1)
        .frame(height: 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(rank), \(row.name), \(TaskStats.watts(row.watts))")
    }
}

// MARK: - Power

private struct PowerPage: View {
    let reading: BatteryReading?
    let limit: Int

    var body: some View {
        if let reading {
            VStack(spacing: 6) {
                LiquidBattery(reading: reading, limit: limit)
                    .frame(height: 50)
                    .overlay(alignment: .topLeading) {
                        QuestionMark("Blue is power from your adapter and green is power from the battery. The number under the level is what the battery gains or loses. The dashed line is your charge limit.")
                    }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible())], spacing: 5) {
                    Fact("Health", String(format: "%.0f%%", reading.health), "How much charge the battery can hold compared with when it was new.")
                    Fact("Cycles", "\(reading.cycles)", "How many full charges the battery has used so far. It wears a little with each one.")
                    Fact("True charge", String(format: "%.1f%%", reading.truePercent), "The level straight from the battery, before macOS adjusts it.")
                    Fact("Temperature", String(format: "%.0f°", reading.temperature), "Battery temperature in Celsius. White is just right (10 to 35°), blue is too cold, orange is warm and red is too hot (40° and up).",
                         color: temperatureColor(reading.temperature))
                    Fact("Charger", reading.adapterMaxWatts > 0 ? "\(reading.adapterMaxWatts) W" : "None", "The most power your charger can supply.")
                    Fact(reading.charging ? "Until full" : "Time left", reading.minutesLeft.map { "\($0 / 60)h \($0 % 60)m" } ?? "–", reading.charging ? "How long macOS thinks it will take to charge." : "How long macOS thinks the battery will last.")
                }
            }
        } else {
            Text("Reading…").font(.system(size: 11)).foregroundStyle(.gray).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Batteries last longest between about 10 and 35 degrees. Compared as shown, so the number and color always agree.
func temperatureColor(_ celsius: Double) -> Color {
    switch celsius.rounded() {
    case ..<10: Color(red: 0.35, green: 0.75, blue: 1)
    case ...35: .white
    case ..<40: .orange
    default: Color(red: 1, green: 0.35, blue: 0.3)
    }
}

// MARK: - Options

private struct OptionsPage: View {
    @ObservedObject var battery: BatteryManager
    @AppStorage(SmartAlerts.key) private var alerts = true

    var body: some View {
        FadingScroll {
            VStack(spacing: 0) {
                line("Smart alerts", "The notch tells you when your charger can't keep up, the battery gets hot, or an app suddenly uses a lot of power.") {
                    Toggle("Smart alerts", isOn: $alerts).toggleStyle(.switch).controlSize(.mini).labelsHidden()
                }
                row("Sailing", "Lets the battery drift down this far below your limit before charging again, to avoid lots of tiny top-ups.", \.sailing) { stepper(\.sailingDrop, 2...40, 1) { "\($0)%" } }
                row("Heat protection", "Pauses charging when the battery reaches this temperature, and carries on once it cools.", \.heatProtection) { stepper(\.maxTemperature, 30...50, 1) { "\($0)°" } }
                row("Drain to limit automatically", "If the battery is above your limit, your Mac runs on it, even plugged in, until it's back down.", \.drainToLimit) { EmptyView() }
                row("Pause while asleep", "Stops charging while your Mac is asleep.", \.pauseInSleep) { EmptyView() }
                row("Stay awake until charged", "Keeps your Mac from sleeping while it charges, until it reaches your limit.", \.stayAwake) { EmptyView() }
                line("Calibrate", "Calibrates by itself this often, when plugged in. Click the setting to change it.") {
                    choice([0, 14, 30, 60, 90], battery.config.calibrateEveryDays, { $0 == 0 ? "Never" : "Every \($0) days" }) { new in battery.update { $0.calibrateEveryDays = new } }
                }
                line("MagSafe light", "The light on the charging plug. Automatic: macOS decides. Status: orange below your limit, green at it. Click to change.") {
                    choice(BatteryConfig.Light.allCases, battery.config.light, { ["system": "Automatic", "status": "Status", "off": "Off"][$0.rawValue]! }) { new in battery.update { $0.light = new } }
                }
            }
        }
        .disabled(!battery.helperRunning)
        .opacity(battery.helperRunning ? 1 : 0.6)
    }

    private func line<Control: View>(_ name: String, _ help: String, @ViewBuilder _ control: () -> Control) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 3) {
                Text(name).foregroundStyle(.white)
                QuestionMark(help)
            }
            Spacer(minLength: 4)
            control()
        }
        .font(.system(size: 11))
        .frame(height: 23)
    }

    private func row<Extra: View>(_ name: String, _ help: String, _ key: WritableKeyPath<BatteryConfig, Bool>, @ViewBuilder _ extra: () -> Extra) -> some View {
        line(name, help) {
            if battery.config[keyPath: key] { extra() }
            Toggle(name, isOn: Binding { battery.config[keyPath: key] } set: { new in battery.update { $0[keyPath: key] = new } })
                .toggleStyle(.switch).controlSize(.mini).labelsHidden()
        }
    }

    private func stepper(_ key: WritableKeyPath<BatteryConfig, Int>, _ range: ClosedRange<Int>, _ step: Int, _ text: (Int) -> String) -> some View {
        let value = battery.config[keyPath: key]
        return Nudge(text: text(value), width: 34) { direction in
            battery.update { $0[keyPath: key] = min(max(value + direction * step, range.lowerBound), range.upperBound) }
        }
    }

    /// Clicking moves to the next choice. A pop-up menu would take the pointer off the notch and close it.
    private func choice<T: Equatable>(_ all: [T], _ now: T, _ name: (T) -> String, _ set: @escaping (T) -> Void) -> some View {
        Button {
            set(all[((all.firstIndex(of: now) ?? -1) + 1) % all.count])
        } label: {
            HStack(spacing: 4) {
                Text(name(now)).foregroundStyle(.white)
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(.gray)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct Nudge: View {
    let text: String
    let width: CGFloat
    let change: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            button("minus", "Less", -1)
            Text(text).monospacedDigit().foregroundStyle(.white).frame(width: width)
            button("plus", "More", 1)
        }
    }

    private func button(_ icon: String, _ label: String, _ direction: Int) -> some View {
        Button { change(direction) } label: {
            Image(systemName: icon).font(.system(size: 9, weight: .bold)).foregroundStyle(.gray).frame(width: 18, height: 18).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - Schedule

private struct SchedulePage: View {
    @ObservedObject var battery: BatteryManager
    private let actions: [BatteryConfig.Action] = [.topUp, .limit, .discharge, .calibrate]

    var body: some View {
        FadingScroll {
            VStack(spacing: 6) {
                ForEach(battery.config.schedules) { item in entry(item) }
                Button("Add a schedule") { battery.update { $0.schedules.append(.init()) } }
                    .buttonStyle(BatteryPill())
                    .disabled(battery.config.schedules.count >= 20)
                    .overlay(alignment: .trailing) { QuestionMark("Tops up, changes the limit, drains or calibrates by itself at a set time.").padding(.trailing, 5) }
            }
        }
        .disabled(!battery.helperRunning)
        .opacity(battery.helperRunning ? 1 : 0.6)
    }

    private func entry(_ item: BatteryConfig.Schedule) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                Button(name(item.action)) { edit(item) { $0.action = actions[((actions.firstIndex(of: item.action) ?? 0) + 1) % actions.count] } }
                    .foregroundStyle(.white)
                QuestionMark(explanation(item.action) + " Click the name to switch.")
                if item.action == .limit {
                    Nudge(text: "\(item.value)%", width: 32) { direction in edit(item) { $0.value = min(max($0.value + direction * 5, 20), 100) } }
                }
                Spacer(minLength: 0)
                Nudge(text: time(item.minute), width: 54) { direction in edit(item) { $0.minute = ($0.minute + direction * 15 + 1440) % 1440 } }
            }
            HStack(spacing: 3) {
                ForEach(1...7, id: \.self) { day in
                    let on = item.weekdays.contains(day)
                    Button { edit(item) { $0.weekdays.formSymmetricDifference([day]) } } label: {
                        Text(Calendar.current.veryShortWeekdaySymbols[day - 1])
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(on ? .black : .gray)
                            .frame(width: 18, height: 18)
                            .background(on ? Color.white : .white.opacity(0.08), in: Circle())
                    }
                    .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                Spacer(minLength: 0)
                Button { battery.update { $0.schedules.removeAll { $0.id == item.id } } } label: {
                    Image(systemName: "trash").font(.system(size: 10)).foregroundStyle(.gray).frame(width: 18, height: 18).contentShape(Rectangle())
                }
                .accessibilityLabel("Delete schedule")
                Toggle("On", isOn: Binding { item.enabled } set: { new in edit(item) { $0.enabled = new } })
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .medium))
        .padding(6)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        .opacity(item.enabled ? 1 : 0.6)
    }

    private func edit(_ item: BatteryConfig.Schedule, _ change: (inout BatteryConfig.Schedule) -> Void) {
        battery.update { config in
            guard let index = config.schedules.firstIndex(where: { $0.id == item.id }) else { return }
            change(&config.schedules[index])
        }
    }

    private func name(_ action: BatteryConfig.Action) -> String {
        switch action {
        case .topUp: "Top up"
        case .limit: "Set limit"
        case .discharge: "Drain to limit"
        case .calibrate: "Calibrate"
        case .cancel: "Stop"
        }
    }

    private func explanation(_ action: BatteryConfig.Action) -> String {
        switch action {
        case .topUp: "Charges to 100% once, until you unplug."
        case .limit: "Switches to this charge limit until you set another."
        case .discharge: "Runs on the battery until it's down to your limit."
        case .calibrate: "Charges to 100%, drains to 15%, then refills."
        case .cancel: "Goes back to your own charge limit."
        }
    }

    private func time(_ minute: Int) -> String {
        let date = Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}
