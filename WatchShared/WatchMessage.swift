//
//  WatchMessage.swift
//  EchoAssist
//
//  What the iPhone app and the Watch app say to each other over
//  WatchConnectivity. Compiled into both, so the two can't drift apart.
//
//  The phone does all the listening and transcribing; the Watch shows the
//  result and sends commands. The phone sends a `WatchSnapshot` (the whole
//  visible state, a few times a second at most) and the Watch sends a
//  `WatchCommand`, answered with an error message if it couldn't be done.
//

import Foundation

nonisolated struct WatchSnapshot: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable {
        case idle
        case preparing
        case listening
        case paused
    }

    struct Line: Codable, Equatable, Sendable, Identifiable {
        var id: UUID
        var speaker: String
        var text: String
        /// The block still being spoken, drawn lighter.
        var isOpen: Bool
    }

    var state: State
    var status: String
    /// Where the elapsed-time counter counts up from, paused time excluded.
    var timerStart: Date?
    /// Set while paused: the listening time so far, shown frozen.
    var pausedElapsed: TimeInterval?
    var languageName: String
    /// The last few caption blocks, oldest first.
    var lines: [Line]
    /// Mirrors the phone's Haptics setting, which covers the Watch too.
    var hapticsEnabled: Bool

    static let idle = WatchSnapshot(
        state: .idle, status: "", timerStart: nil, pausedElapsed: nil, languageName: "",
        lines: [], hapticsEnabled: true)
}

nonisolated enum WatchCommand: String, Codable, Sendable {
    case start
    case stop
    case resume
}

nonisolated enum WatchMessageKey {
    /// A JSON-encoded `WatchSnapshot`.
    static let snapshot = "snapshot"
    /// A `WatchCommand` raw value.
    static let command = "command"
    /// In a command's reply: why it failed. Absent on success.
    static let error = "error"
}
