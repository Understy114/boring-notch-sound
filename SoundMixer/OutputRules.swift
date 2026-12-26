import CoreAudio
import Foundation

/// Small decisions about output devices, kept separate so they can be tested alone.
enum OutputRules {
    /// Bluetooth says "aa-bb-cc-dd-ee-ff"; Core Audio says "AA-BB-CC-DD-EE-FF:output".
    static func isSameDevice(uid: String, address: String) -> Bool {
        let wanted = hexDigits(address)
        return wanted.count == 12 && hexDigits(String(uid.prefix(17))) == wanted
    }

    private static func hexDigits(_ text: String) -> String {
        text.uppercased().filter { $0.isHexDigit }
    }

    static func icon(transport: UInt32, name: String) -> String {
        let name = name.lowercased()
        if name.contains("airpods max") { return "airpodsmax" }
        if name.contains("airpods pro") { return "airpodspro" }
        if name.contains("airpods") { return "airpods" }
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: return name.contains("headphone") ? "headphones" : "laptopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return name.contains("speaker") ? "hifispeaker.fill" : "headphones"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        default: return "hifispeaker.fill"
        }
    }

    /// The lower earbud decides. Zero means the device didn't report a level.
    static func battery(single: Int, left: Int, right: Int) -> Int? {
        let buds = [left, right].filter { (1...100).contains($0) }
        return buds.min() ?? ((1...100).contains(single) ? single : nil)
    }
}
