import Foundation
import IOKit

/// Live power readings. macOS's battery report has the same totals, but only updates about once a minute.
enum PowerSensors {
    /// What the whole Mac is drawing right now, screen and connected devices included.
    static func mac() -> Double? { sensor("PSTR") }
    /// What the adapter is supplying right now.
    static func adapter() -> Double? { sensor("PDTR") }

    // MARK: SMC

    private static let connection: io_connect_t? = {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var port: io_connect_t = 0
        return IOServiceOpen(service, mach_task_self_, 0, &port) == KERN_SUCCESS ? port : nil
    }()

    /// Reads one 4-byte decimal sensor. The request and reply are both an 80-byte block.
    private static func sensor(_ name: String) -> Double? {
        guard let connection else { return nil }
        var request = [UInt8](repeating: 0, count: 80), reply = request
        func put(_ value: UInt32, at offset: Int) { withUnsafeBytes(of: value) { request.replaceSubrange(offset..<offset + 4, with: $0) } }
        put(name.utf8.reduce(0) { $0 << 8 | UInt32($1) }, at: 0)
        put(4, at: 28) // size of the value
        request[42] = 5 // "read"
        var size = reply.count
        guard IOConnectCallStructMethod(connection, 2, request, request.count, &reply, &size) == KERN_SUCCESS, reply[40] == 0 else { return nil }
        let value = Double(reply.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 48, as: Float.self) })
        return value.isFinite && value >= 0 && value < 300 ? value : nil
    }

    // MARK: Graphics

    /// Total graphics time each process has used, in seconds.
    static func gpuSeconds() -> [Int32: Double] {
        var result: [Int32: Double] = [:]
        each(matching: "IOAccelerator") { accelerator in
            var children: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &children) == KERN_SUCCESS else { return }
            each(in: children) { client in
                // The creator reads like "pid 598, WindowServer".
                guard let creator = property(client, "IOUserClientCreator") as? String, creator.hasPrefix("pid "),
                      let pid = Int32(creator.dropFirst(4).prefix { $0.isNumber }),
                      let usage = property(client, "AppUsage") as? [[String: Any]] else { return }
                result[pid, default: 0] += usage.reduce(0) { $0 + ((($1["accumulatedGPUTime"] as? NSNumber)?.doubleValue ?? 0) / 1e9) }
            }
        }
        return result
    }

    private typealias Copy = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
    private typealias Subscribe = @convention(c) (UnsafeRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?) -> OpaquePointer?
    private typealias Sample = @convention(c) (OpaquePointer, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias Value = @convention(c) (CFDictionary, Int32) -> Int64
    private typealias Name = @convention(c) (CFDictionary) -> Unmanaged<CFString>?

    /// macOS has no public call for this. If the private one ever goes away, apps just show processor power.
    private static let readGPU: (() -> Double?)? = {
        guard let library = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW) else { return nil }
        func find<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
        guard let copy = find("IOReportCopyChannelsInGroup", Copy.self), let subscribe = find("IOReportCreateSubscription", Subscribe.self),
              let sample = find("IOReportCreateSamples", Sample.self), let value = find("IOReportSimpleGetIntegerValue", Value.self),
              let name = find("IOReportChannelGetChannelName", Name.self), let unit = find("IOReportChannelGetUnitLabel", Name.self),
              let channels = copy("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue() else { return nil }
        // Only follow the one channel that's needed.
        let all = (channels as NSDictionary)["IOReportChannels"] as? [NSDictionary] ?? []
        (channels as NSMutableDictionary)["IOReportChannels"] = all.filter { name($0)?.takeUnretainedValue() as String? == "GPU Energy" }
        var chosen: Unmanaged<CFMutableDictionary>?
        guard let subscription = subscribe(nil, channels, &chosen, 0, nil), let chosen = chosen?.takeRetainedValue() else { return nil }
        return {
            guard let reading = sample(subscription, chosen, nil)?.takeRetainedValue() as NSDictionary?,
                  let channel = (reading["IOReportChannels"] as? [NSDictionary])?.first else { return nil }
            let scale = switch (unit(channel)?.takeUnretainedValue() as String?)?.trimmingCharacters(in: .whitespaces) { case "mJ": 1e3; case "uJ": 1e6; default: 1e9 }
            return Double(value(channel, 0)) / scale
        }
    }()

    /// Energy the graphics chip has used so far, in joules.
    static func gpuJoules() -> Double? { readGPU?() }

    // MARK: Connected devices

    /// Names of phones and tablets charging from this Mac.
    static func chargingDevices() -> [String] {
        var names: [String] = []
        each(matching: "IOUSBHostDevice") { device in
            guard (property(device, "idVendor") as? NSNumber)?.intValue == 0x05AC, let name = property(device, "USB Product Name") as? String,
                  ["iPhone", "iPad", "iPod"].contains(name) else { return }
            names.append(name)
        }
        return names
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func each(matching name: String, _ body: (io_object_t) -> Void) {
        var found: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &found) == KERN_SUCCESS else { return }
        each(in: found, body)
    }

    private static func each(in iterator: io_iterator_t, _ body: (io_object_t) -> Void) {
        defer { IOObjectRelease(iterator) }
        while case let entry = IOIteratorNext(iterator), entry != 0 { body(entry); IOObjectRelease(entry) }
    }
}
