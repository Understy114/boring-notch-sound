// Plays another process's tone through AppTap and measures what comes out.
import AppKit
import CoreAudio

let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("tapcheck.txt")
let handle: FileHandle = {
    FileManager.default.createFile(atPath: logURL.path, contents: nil)
    return try! FileHandle(forWritingTo: logURL)
}()
func log(_ text: String) { handle.write(Data((text + "\n").utf8)) }
nonisolated(unsafe) var peak: Float = 0

func object(_ pid: pid_t) -> AudioObjectID {
    var pid = pid, object = AudioObjectID(0), size = UInt32(4)
    var address = AudioObjectID.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
    AudioObjectGetPropertyData(.system, &address, 4, &pid, &size, &object)
    return object
}

/// Listens to our own output without changing it.
func startMeter() throws {
    let description = CATapDescription(stereoMixdownOfProcesses: [object(getpid())])
    description.isPrivate = true
    var tap = AudioObjectID(0), device = AudioObjectID(0)
    var proc: AudioDeviceIOProcID?
    try checkAudio(AudioHardwareCreateProcessTap(description, &tap), "meter tap")
    let config: [String: Any] = [kAudioAggregateDeviceNameKey: "Meter", kAudioAggregateDeviceUIDKey: UUID().uuidString,
        kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceTapAutoStartKey: true,
        kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]]]
    try checkAudio(AudioHardwareCreateAggregateDevice(config as CFDictionary, &device), "meter device")
    try checkAudio(AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { _, input, _, _, _ in
        for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            for i in 0..<Int(buffer.mDataByteSize) / 4 { peak = max(peak, abs(data[i])) }
        }
    }, "meter proc")
    try checkAudio(AudioDeviceStart(device, proc), "meter start")
}

func run() async {
    let deadline = Date() + 45
    if AudioAccess.status != .allowed { AudioAccess.request {} }
    while AudioAccess.status != .allowed, Date() < deadline { try? await Task.sleep(for: .milliseconds(300)) }
    guard AudioAccess.status == .allowed else { log("DONE no permission: \(AudioAccess.status)"); exit(1) }
    do {
        let source = object(pid_t(CommandLine.arguments[1])!)
        let tap = try AppTap(processes: [source], outputUID: AudioObjectID.defaultOutputUID!, gain: 1)
        try tap.start()
        try await Task.sleep(for: .milliseconds(300))
        try startMeter()
        var levels: [Float] = []
        for level in [1.0, 0.4, 0.0, 1.0] {
            tap.setGain(MixerSetting(level: level).gain)
            try await Task.sleep(for: .milliseconds(500)); peak = 0
            try await Task.sleep(for: .seconds(1)); levels.append(peak)
            log("slider \(level): peak \(peak)")
        }
        log("tone still reported as playing: \(source.read(kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1)")
        let ratio = levels[1] / levels[0]
        let ok = levels[0] > 0.01 && abs(ratio - 0.16) < 0.01 && levels[2] < 0.0001 && abs(levels[3] / levels[0] - 1) < 0.02
        log("DONE \(ok ? "PASS" : "FAIL") ratio \(ratio)")
        exit(ok ? 0 : 1)
    } catch { log("DONE error \(error)"); exit(1) }
}

@main struct TapCheck {
    static func main() {
        Task.detached { await run() }
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApplication.shared.run()
    }
}
