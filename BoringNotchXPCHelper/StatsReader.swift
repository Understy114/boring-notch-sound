import Darwin
import Foundation
import IOKit

enum StatsReader {
    static func read() -> StatsSnapshot {
        let gpu = PowerSensors.gpuSeconds()
        return StatsSnapshot(time: ProcessInfo.processInfo.systemUptime, cpuTicks: cpuTicks(), memoryUsed: memoryUsed(),
                             memoryTotal: ProcessInfo.processInfo.physicalMemory, systemWatts: BatteryBridge.reading()?.macWatts,
                             processes: processes(gpu), gpuSeconds: gpu.values.reduce(0, +), gpuJoules: PowerSensors.gpuJoules(), devices: PowerSensors.chargingDevices())
    }

    private static let secondsPerTick: Double = {
        var info = mach_timebase_info()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom) / 1e9
    }()

    private static let responsiblePID: (@convention(c) (pid_t) -> pid_t)? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) (pid_t) -> pid_t).self)
    }()

    /// macOS only allows this for the user's own processes, so system-owned ones are left out.
    private static func processes(_ gpu: [Int32: Double]) -> [StatsSnapshot.Process] {
        var pids = [pid_t](repeating: 0, count: 8192)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        return pids.prefix(max(count, 0)).compactMap { pid in
            var usage = rusage_info_v6()
            let status = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
            }
            guard status == 0 else { return nil }
            var name = [CChar](repeating: 0, count: 256)
            proc_name(pid, &name, UInt32(name.count))
            let owner = responsiblePID?(pid) ?? pid
            return .init(pid: pid, owner: owner > 0 ? owner : pid, name: String(cString: name),
                         cpuSeconds: Double(usage.ri_user_time &+ usage.ri_system_time) * secondsPerTick,
                         memory: usage.ri_phys_footprint, energy: usage.ri_energy_nj, gpuSeconds: gpu[pid] ?? 0)
        }
    }

    private static func cpuTicks() -> [UInt32] {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard status == KERN_SUCCESS else { return [] }
        return [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3]
    }

    /// The same sum Activity Monitor shows as "Memory Used".
    private static func memoryUsed() -> UInt64 {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard status == KERN_SUCCESS else { return 0 }
        let app = UInt64(info.internal_page_count) - min(UInt64(info.purgeable_count), UInt64(info.internal_page_count))
        return (app + UInt64(info.wire_count) + UInt64(info.compressor_page_count)) * UInt64(vm_kernel_page_size)
    }

    private static let host = mach_host_self()
}

extension PropertyListEncoder {
    static var binary: PropertyListEncoder {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return encoder
    }
}
