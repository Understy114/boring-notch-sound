import Foundation

/// macOS has no public way to ask whether audio capture is allowed, so this uses the private
/// TCC calls. If they ever go away, `status` is `.unknown` and the mixer leaves apps alone.
enum AudioAccess {
    enum Status { case allowed, denied, unknown }

    private static let service = "kTCCServiceAudioCapture" as CFString
    private static let library = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)

    static var status: Status {
        typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
        guard let library, let symbol = dlsym(library, "TCCAccessPreflight") else { return .unknown }
        switch unsafeBitCast(symbol, to: Preflight.self)(service, nil) {
        case 0: return .allowed
        case 1: return .denied
        default: return .unknown
        }
    }

    static func request(_ done: @escaping () -> Void) {
        typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void
        guard let library, let symbol = dlsym(library, "TCCAccessRequest") else { return done() }
        unsafeBitCast(symbol, to: Request.self)(service, nil) { _ in DispatchQueue.main.async(execute: done) }
    }
}
