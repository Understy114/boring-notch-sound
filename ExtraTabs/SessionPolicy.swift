import Foundation

/// Spots the moment a Claude session finishes or starts waiting for the user.
struct SessionPolicy {
    struct Event: Equatable {
        var id: String
        var needsYou: Bool
        var worked: TimeInterval
    }

    /// Shorter work is a quick reply the user is most likely still looking at.
    static let shortest: TimeInterval = 15

    private struct Track { var began: TimeInterval?, state: AITaskState, told: Bool }
    private var tracks: [String: Track] = [:]
    private var started = false

    mutating func check(_ sessions: [(id: String, state: AITaskState, since: TimeInterval)], now: TimeInterval) -> [Event] {
        var events: [Event] = [], next: [String: Track] = [:]
        for session in sessions {
            // Nothing that was already over when the app opened is news.
            var track = tracks[session.id] ?? Track(began: nil, state: session.state, told: session.state != .working && !started)
            let settled = track.state == session.state
            switch session.state {
            case .working:
                if track.began == nil { track.began = started ? now : min(session.since, now) }
                track.told = false
            case .waiting:
                if settled, !track.told { track.told = true; events.append(.init(id: session.id, needsYou: true, worked: now - (track.began ?? now))) }
            case .idle:
                // Two readings in a row, because sessions can rest for a moment between steps.
                if settled {
                    if !track.told, let began = track.began, now - began >= Self.shortest { events.append(.init(id: session.id, needsYou: false, worked: now - began)) }
                    track.told = true
                    track.began = nil
                }
            }
            track.state = session.state
            next[session.id] = track
        }
        tracks = next
        started = true
        return events
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if seconds < 60 { return "\(Int(seconds)) seconds" }
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60)h \(minutes % 60)m"
    }
}
