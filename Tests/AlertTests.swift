import AppKit

func alertTests() {
    func battery(_ watts: Double, _ degrees: Double = 30) -> BatteryReading { var b = BatteryReading(); b.pluggedIn = true; b.batteryWatts = watts; b.temperature = degrees; return b }
    func run(_ policy: inout AlertPolicy, _ minutes: Range<Int>, _ sample: (Int) -> AlertPolicy.Sample) -> [(Int, SmartAlert)] {
        minutes.compactMap { minute in var s = sample(minute); s.time = Double(minute) * 60; return policy.check(s).map { (minute, $0) } }
    }
    var weak = AlertPolicy()
    let told = run(&weak, 0..<130) { _ in .init(time: 0, battery: battery(-7), shouldCharge: true, devices: ["iPhone"]) }
    check(told.map(\.0) == [2, 122], "weak charger is told after 3 minutes, then not for 2 hours")
    check(told.first?.1.detail == "Losing 7 W while plugged in, iPhone is charging too", "weak charger names the phone")
    var drain = AlertPolicy()
    check(run(&drain, 0..<20) { _ in .init(time: 0, battery: battery(-20), shouldCharge: false) }.isEmpty, "draining on purpose is not a weak charger")
    var blip = AlertPolicy()
    check(run(&blip, 0..<20) { .init(time: 0, battery: battery($0 % 3 == 2 ? 5 : -7), shouldCharge: true) }.isEmpty, "a short dip is not a weak charger")

    var heat = AlertPolicy()
    let hot = run(&heat, 0..<100) { .init(time: 0, battery: battery(0, $0 < 50 ? 41 : $0 < 60 ? 36 : 42)) }
    check(hot.map(\.0) == [0, 60], "heat is told once until it has cooled")

    func app(_ watts: Double, _ id: String = "a") -> AlertPolicy.App { .init(id: id, name: "Chrome", watts: watts) }
    var jump = AlertPolicy()
    let jumped = run(&jump, 0..<50) { .init(time: 0, apps: [app($0 < 10 ? 1 : 8)]) }
    check(jumped.map(\.0) == [11] && jumped.first?.1.detail == "8.0 W, up from 1.0 W", "a jump is told once, a minute after it starts")
    var steady = AlertPolicy()
    check(run(&steady, 0..<50) { _ in .init(time: 0, apps: [app(8)]) }.isEmpty, "an app that was always busy is not sudden")
    var burst = AlertPolicy()
    check(run(&burst, 0..<50) { .init(time: 0, apps: [app($0 == 20 ? 15 : 1)]) }.isEmpty, "a one-minute burst is ignored")
    var fresh = AlertPolicy()
    check(run(&fresh, 0..<30) { .init(time: 0, apps: $0 < 20 ? [] : [app(9)]) }.map(\.0) == [21], "a newly opened heavy app is told")
}

func clipboardTests() {
    func text(_ s: String) -> ClipboardItem { .init(kind: .text, title: s, contents: [["public.utf8-plain-text": Data(s.utf8)]]) }
    var store = ClipboardStore()
    for n in 1...25 { store.add(text("\(n)")) }
    check(store.items.count == 20 && store.items.first?.title == "25" && store.items.last?.title == "6", "keeps the last 20 copies")
    store.add(text("10"))
    check(store.items.count == 20 && store.items.first?.title == "10", "copying the same thing again moves it up")
    store.moveToTop(store.items[5].id); store.remove(store.items[0].id)
    check(store.items.count == 19, "one item can be removed")
    check(!ClipboardStore.mayKeep(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]), "passwords from password managers are skipped")
    check(ClipboardStore.mayKeep(types: ["public.utf8-plain-text"]) && !ClipboardStore.mayKeep(types: []), "ordinary text is kept")
    let big = { (n: Int) in ClipboardItem(kind: .image, title: "\(n)", contents: [["public.png": Data(repeating: UInt8(n), count: 25_000_000)]]) }
    store.clear(); (1...4).forEach { store.add(big($0)) }
    check(store.items.map(\.title) == ["4", "3"], "large images can't pile up in memory")
}

func sessionTests() {
    /// Plays one state per three seconds: w working, n needs the user, i idle, - gone.
    func play(_ script: String, _ policy: SessionPolicy = SessionPolicy()) -> [(Int, SessionPolicy.Event)] {
        var policy = policy, told: [(Int, SessionPolicy.Event)] = []
        for (step, letter) in script.enumerated() {
            let state: AITaskState? = letter == "w" ? .working : letter == "n" ? .waiting : letter == "i" ? .idle : nil
            for event in policy.check(state.map { [("a", $0, 0)] } ?? [], now: 1000 + Double(step) * 3) { told.append((step, event)) }
        }
        return told
    }
    let done = play("iiwwwwwwwwiiiii")
    check(done.count == 1 && done[0].0 == 11 && !done[0].1.needsYou && done[0].1.worked == 27, "a finished session is told once")
    check(play("iiwwiiii").isEmpty, "a quick reply isn't news")
    check(play("iiiiii").isEmpty && play("nnnn").isEmpty, "nothing already over at launch is told")
    check(play("iwwwwwwwiwwwwwii").count == 1, "a moment's rest between steps isn't finishing")
    let asks = play("iwwnnnnwwwwwwii")
    check(asks.map(\.1.needsYou) == [true, false], "a question is told once, then the finish")
    check(play("iwwwwwwwww---").isEmpty, "closing a session isn't finishing")
    check(play("-wwwwwwwwii").count == 1, "a session opened later is followed")
    check(SessionPolicy.duration(40) == "40 seconds" && SessionPolicy.duration(720) == "12 min" && SessionPolicy.duration(5400) == "1h 30m", "durations read well")
}
