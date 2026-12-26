import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) { print(ok ? "ok   " : "FAIL ", name); if !ok { failures += 1 } }

@main struct Tests {
    static func main() {
        var m = MixerModel()
        check(m.setting(for: "a").isDefault, "unknown app is at full volume")
        check(m.syncLevel(for: []) == nil, "no apps, nothing to sync")

        m.setLevel(1.7, for: "a"); check(m.setting(for: "a").level == 1, "level capped at 1")
        m.setLevel(-3, for: "a"); check(m.setting(for: "a").level == 0, "level floored at 0")
        m.setLevel(.nan, for: "a"); check(m.setting(for: "a").level == 0, "bad number ignored")

        m = MixerModel(settings: ["a": .init(level: 0.3)])
        check(m.syncLevel(for: ["a", "b"]) == 0.3, "sync uses first app when none moved")
        m.setLevel(0.4, for: "b")
        check(m.syncLevel(for: ["a", "b"]) == 0.4, "sync uses last moved app")

        m.toggleMute("c")
        m.syncAll(["a", "b", "c"])
        check(["a", "b", "c"].allSatisfy { m.setting(for: $0).level == 0.4 }, "sync sets every app")
        check(m.setting(for: "c").muted && m.setting(for: "c").gain == 0, "muted app stays silent after sync")
        check(m.canUndo, "undo offered")
        m.undoSync()
        check(m.setting(for: "a").level == 0.3 && m.setting(for: "c").level == 1 && !m.canUndo, "undo restores levels")
        m.syncAll(["a"]); m.expireUndo(); m.undoSync()
        check(m.setting(for: "a").level == 0.4, "expired undo does nothing")

        m.setLevel(0.5, for: "c"); check(!m.setting(for: "c").muted, "moving a slider unmutes")
        m.toggleMute("c")
        let saved = MixerModel.decode(m.encoded())
        check(saved.setting(for: "c") == .init(level: 0.5, muted: true), "level and mute survive a reload")
        check(MixerModel.decode(Data("junk".utf8)).settings.isEmpty, "damaged save falls back to defaults")

        var list = AppList(); let t = Date()
        list.update(playing: ["b"], running: ["a", "b"], now: t)
        list.update(playing: ["a"], running: ["a", "b"], now: t + 5)
        check(list.ids == ["b", "a"], "new apps go last, order is stable")
        list.update(playing: ["a"], running: ["a", "b"], now: t + 29); check(list.ids == ["b", "a"], "quiet app lingers")
        list.update(playing: ["a"], running: ["a", "b"], now: t + 31); check(list.ids == ["a"], "quiet app leaves after 30 s")
        list.update(playing: [], running: ["b"], now: t + 32); check(list.ids.isEmpty, "app that quit leaves at once")
        outputRulesTests()
        taskStatsTests()
        aiStatsTests()
        batteryPolicyTests()
        alertTests()
        clipboardTests()
        sessionTests()
        print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1)
    }
}
