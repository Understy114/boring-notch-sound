import AppKit
import CoreAudio
import CoreBluetooth
import IOBluetooth

struct AudioOutput: Identifiable, Equatable {
    let id: AudioObjectID
    let uid: String
    let name: String
    let icon: String
}

struct BluetoothAudioDevice: Identifiable, Equatable {
    let id: String
    let name: String
    let isConnected: Bool
    let battery: Int?
}

/// Chooses where the Mac plays sound and connects paired Bluetooth headphones and speakers.
@MainActor
final class OutputManager: ObservableObject {
    enum BluetoothState: Equatable { case waiting, denied, off, ready }

    static let shared = OutputManager()

    @Published private(set) var outputs: [AudioOutput] = []
    @Published private(set) var currentUID: String?
    @Published private(set) var bluetooth = BluetoothState.waiting
    @Published private(set) var devices: [BluetoothAudioDevice] = []
    @Published private(set) var busy: Set<String> = []
    @Published private(set) var message: String?

    private var permissionPrompt: CBCentralManager?
    private var timer: Timer?
    /// The device to switch to once it finishes connecting, unless the user picks another output.
    private var switchTo: String?

    private init() {
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = AudioObjectID.address(selector)
            AudioObjectAddPropertyListenerBlock(.system, &address, .main) { [weak self] _, _ in
                Task { @MainActor in self?.refreshOutputs() }
            }
        }
        refreshOutputs()
    }

    var currentIcon: String { outputs.first { $0.uid == currentUID }?.icon ?? "hifispeaker.fill" }

    func panelOpened() {
        message = nil
        refreshOutputs()
        refreshBluetooth()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshBluetooth() }
        }
    }

    func panelClosed() {
        timer?.invalidate()
        timer = nil
    }

    func select(_ output: AudioOutput) {
        switchTo = nil
        play(on: output)
    }

    func toggleConnection(_ device: BluetoothAudioDevice) {
        guard busy.insert(device.id).inserted else { return }
        message = nil
        let address = device.id, name = device.name, disconnecting = device.isConnected
        if !disconnecting { switchTo = address }
        Task {
            // Connecting can take 15 seconds when the device is out of range.
            let status = await Task.detached { () -> IOReturn in
                guard let device = IOBluetoothDevice(addressString: address) else { return kIOReturnNoDevice }
                return disconnecting ? device.closeConnection() : device.openConnection()
            }.value
            if status != kIOReturnSuccess {
                message = disconnecting ? "Couldn't disconnect \(name)." : "Couldn't connect to \(name). Check that it's on and nearby."
            } else if !disconnecting {
                await switchWhenReady(address, name)
            }
            if switchTo == address { switchTo = nil }
            busy.remove(address)
            refreshBluetooth()
        }
    }

    func openBluetoothSettings() { open("com.apple.BluetoothSettings") }
    func openPrivacySettings() { open("com.apple.preference.security?Privacy_Bluetooth") }

    private func open(_ pane: String) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:\(pane)")!) }

    private func switchWhenReady(_ address: String, _ name: String) async {
        for _ in 0..<20 {
            guard switchTo == address else { return }
            refreshOutputs()
            if let output = outputs.first(where: { OutputRules.isSameDevice(uid: $0.uid, address: address) }) { return play(on: output) }
            try? await Task.sleep(for: .milliseconds(500))
        }
        message = "\(name) connected, but it isn't available for sound yet."
    }

    private func play(on output: AudioOutput) {
        var address = AudioObjectID.address(kAudioHardwarePropertyDefaultOutputDevice)
        var id = output.id
        let status = AudioObjectSetPropertyData(.system, &address, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &id)
        message = status == noErr ? nil : "Couldn't switch to \(output.name)."
        refreshOutputs()
    }

    private func refreshOutputs() {
        let found = AudioObjectID.system.readIDs(kAudioHardwarePropertyDevices).compactMap { id -> AudioOutput? in
            guard id.read(kAudioDevicePropertyDeviceCanBeDefaultDevice, UInt32(0), kAudioObjectPropertyScopeOutput) == 1,
                  id.read(kAudioDevicePropertyIsHidden, UInt32(0)) != 1,
                  let uid = id.readString(kAudioDevicePropertyDeviceUID),
                  let name = id.readString(kAudioObjectPropertyName), name != AppTap.deviceName else { return nil }
            let transport = id.read(kAudioDevicePropertyTransportType, UInt32(0)) ?? 0
            return AudioOutput(id: id, uid: uid, name: name, icon: OutputRules.icon(transport: transport, name: name))
        }
        if found != outputs { outputs = found }
        let uid = AudioObjectID.defaultOutputUID
        if uid != currentUID { currentUID = uid }
    }

    private func refreshBluetooth() {
        switch CBCentralManager.authorization {
        case .notDetermined:
            // Creating a manager is what makes macOS ask for permission.
            if permissionPrompt == nil { permissionPrompt = CBCentralManager(delegate: nil, queue: nil) }
            bluetooth = .waiting
            return
        case .allowedAlways: break
        default: bluetooth = .denied; return
        }
        permissionPrompt = nil
        guard IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON else { bluetooth = .off; return }

        let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        let found = paired.filter { $0.deviceClassMajor == BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorAudio) }.map { device in
            BluetoothAudioDevice(id: device.addressString, name: device.name ?? "Unnamed device",
                                 isConnected: device.isConnected(), battery: device.isConnected() ? Self.battery(of: device) : nil)
        }.sorted { ($0.isConnected ? 0 : 1, $0.name.lowercased()) < ($1.isConnected ? 0 : 1, $1.name.lowercased()) }
        if found != devices { devices = found }
        if bluetooth != .ready { bluetooth = .ready }
    }

    /// macOS has no public call for headphone battery, so ask only if the private one exists.
    private static func battery(of device: IOBluetoothDevice) -> Int? {
        func level(_ key: String) -> Int {
            device.responds(to: Selector((key))) ? (device.value(forKey: key) as? NSNumber)?.intValue ?? 0 : 0
        }
        return OutputRules.battery(single: level("batteryPercentSingle"), left: level("batteryPercentLeft"), right: level("batteryPercentRight"))
    }
}
