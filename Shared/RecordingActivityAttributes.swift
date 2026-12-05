//
//  RecordingActivityAttributes.swift
//  EchoAssist
//
//  What the recording Live Activity shows. The app starts and updates it
//  (Support/LiveActivityController.swift); the widget extension draws it
//  (EchoAssistWidgets/RecordingLiveActivity.swift).
//

import ActivityKit
import Foundation

nonisolated struct RecordingActivityAttributes: ActivityAttributes {
    nonisolated struct ContentState: Codable, Hashable {
        /// Where the elapsed-time counter counts up from: the recording's
        /// start, moved later by any time spent paused, so the counter shows
        /// listening time. Counting is done by the system, so the activity
        /// needs no updates just to tick.
        var timerStart: Date
        /// Set while paused: the listening time so far, shown frozen.
        var pausedElapsed: TimeInterval?
        /// The most recent caption, updated every few seconds at most.
        var latestCaption: String?
    }

    /// `EchoTheme.rawValue` of the theme picked when the recording started.
    var themeName: String
}
