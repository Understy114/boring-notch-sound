import CoreAudio
import Foundation

/// Silences one app's own output and plays it back at a chosen level.
///
/// The app stays silent for as long as this object exists, even before `start()`, so an app
/// with a saved low level never gets a burst of full volume. macOS removes the tap if we exit.
final class AppTap {
    static let deviceName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Notch volume"

    let processes: [AudioObjectID]
    let outputUID: String
    private(set) var isRunning = false

    private var tap = AudioObjectID(0)
    private var aggregate = AudioObjectID(0)
    private var ioProc: AudioDeviceIOProcID?
    /// [0] is the target level, written by us. [1] is the current level, owned by the audio thread.
    private let gains = UnsafeMutablePointer<Float>.allocate(capacity: 2)

    init(processes: [AudioObjectID], outputUID: String, gain: Float) throws {
        self.processes = processes
        self.outputUID = outputUID
        gains[0] = gain
        gains[1] = gain
        do {
            let description = CATapDescription(stereoMixdownOfProcesses: processes)
            description.name = Self.deviceName
            description.isPrivate = true
            description.muteBehavior = .muted
            try checkAudio(AudioHardwareCreateProcessTap(description, &tap), "create tap")
            try createAggregate(tapUID: description.uuid.uuidString)
            try createIOProc()
        } catch {
            tearDown()
            throw error
        }
    }

    deinit {
        tearDown()
        gains.deallocate()
    }

    func setGain(_ gain: Float) { gains[0] = gain }

    func start() throws {
        guard !isRunning else { return }
        try checkAudio(AudioDeviceStart(aggregate, ioProc), "start")
        isRunning = true
    }

    func stop() {
        guard isRunning else { return }
        AudioDeviceStop(aggregate, ioProc)
        isRunning = false
    }

    private func createAggregate(tapUID: String) throws {
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: Self.deviceName,
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: tapUID,
                kAudioSubTapDriftCompensationKey: true
            ]]
        ]
        try checkAudio(AudioHardwareCreateAggregateDevice(description as CFDictionary, &aggregate), "create device")
    }

    private func createIOProc() throws {
        let rate = aggregate.read(kAudioDevicePropertyNominalSampleRate, Float64(0)) ?? 48_000
        // Reaches about 98% of a new level in 20 ms.
        let smoothing = Float(1 - exp(-1 / (0.005 * max(rate, 8_000))))
        let gains = gains
        try checkAudio(AudioDeviceCreateIOProcIDWithBlock(&ioProc, aggregate, nil) { _, input, _, output, _ in
            AppTap.render(input, output, gains, smoothing)
        }, "create playback")
        ignoreDeviceInputs()
    }

    /// A headset's own microphone shows up beside the tap. Turning it off keeps the mic idle.
    private func ignoreDeviceInputs() {
        let streams = aggregate.readIDs(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput).count
        guard streams > 1, let ioProc else { return }
        let flagsOffset = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn)!
        let size = flagsOffset + streams * MemoryLayout<UInt32>.size
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment)
        defer { raw.deallocate() }
        raw.initializeMemory(as: UInt8.self, repeating: 0, count: size)
        raw.storeBytes(of: unsafeBitCast(ioProc, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        raw.storeBytes(of: UInt32(streams), toByteOffset: MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mNumberStreams)!, as: UInt32.self)
        raw.storeBytes(of: 1, toByteOffset: flagsOffset + (streams - 1) * MemoryLayout<UInt32>.size, as: UInt32.self)
        var address = AudioObjectID.address(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput)
        AudioObjectSetPropertyData(aggregate, &address, 0, nil, UInt32(size), raw)
    }

    /// Runs on the audio thread: no allocation, locks or logging.
    private static func render(_ input: UnsafePointer<AudioBufferList>, _ output: UnsafeMutablePointer<AudioBufferList>,
                               _ gains: UnsafeMutablePointer<Float>, _ smoothing: Float) {
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        for buffer in outputs { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }

        // The tap is always the last input; anything before it belongs to the device.
        guard inputs.count > 0, outputs.count > 0 else { return }
        let source = inputs[inputs.count - 1]
        let sourceChannels = Int(source.mNumberChannels)
        guard sourceChannels > 0, let samples = source.mData?.assumingMemoryBound(to: Float.self) else { return }

        let first = outputs[0]
        let firstChannels = Int(first.mNumberChannels)
        guard firstChannels > 0, let left = first.mData?.assumingMemoryBound(to: Float.self) else { return }
        var right: UnsafeMutablePointer<Float>?
        var rightStride = firstChannels
        if firstChannels > 1 {
            right = left + 1
        } else if outputs.count > 1, let data = outputs[1].mData {
            right = data.assumingMemoryBound(to: Float.self)
            rightStride = Int(outputs[1].mNumberChannels)
        }

        let bytes = MemoryLayout<Float>.size
        let frames = min(Int(source.mDataByteSize) / (bytes * sourceChannels), Int(first.mDataByteSize) / (bytes * firstChannels))
        let target = gains[0]
        var gain = gains[1]
        for frame in 0..<frames {
            gain += (target - gain) * smoothing
            let l = samples[frame * sourceChannels] * gain
            let r = sourceChannels > 1 ? samples[frame * sourceChannels + 1] * gain : l
            if let right {
                left[frame * firstChannels] = l
                right[frame * rightStride] = r
            } else {
                left[frame * firstChannels] = (l + r) / 2
            }
        }
        gains[1] = abs(target - gain) < 0.0001 ? target : gain
    }

    private func tearDown() {
        stop()
        if let ioProc { AudioDeviceDestroyIOProcID(aggregate, ioProc) }
        if aggregate != 0 { AudioHardwareDestroyAggregateDevice(aggregate) }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap) }
        ioProc = nil
        aggregate = 0
        tap = 0
    }
}

/// Owns every tap and does the slow Core Audio work off the main thread.
final class TapEngine {
    struct Request: Equatable {
        var processes: [AudioObjectID]
        var gain: Float
        var playing: Bool
    }

    private let queue = DispatchQueue(label: "sound-mixer.taps", qos: .userInitiated)
    private var taps: [String: AppTap] = [:]

    /// Makes the live taps match `requests`. Apps that aren't listed get their normal sound back.
    func apply(_ requests: [String: Request], outputUID: String?, rebuild: Bool = false, completion: ((AudioError?) -> Void)? = nil) {
        queue.async { [self] in
            var failure: AudioError?
            if rebuild { taps = [:] }
            for id in taps.keys where requests[id] == nil { taps[id] = nil }
            for (id, request) in requests {
                guard let outputUID else { taps[id] = nil; continue }
                do {
                    if taps[id]?.processes != request.processes || taps[id]?.outputUID != outputUID {
                        taps[id] = nil
                        taps[id] = try AppTap(processes: request.processes, outputUID: outputUID, gain: request.gain)
                    }
                    taps[id]?.setGain(request.gain)
                    if request.playing { try taps[id]?.start() } else { taps[id]?.stop() }
                } catch {
                    // Dropping the tap gives the app its normal sound back.
                    taps[id] = nil
                    failure = error as? AudioError
                }
            }
            if let completion { DispatchQueue.main.async { completion(failure) } }
        }
    }
}
