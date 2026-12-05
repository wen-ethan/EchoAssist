//
//  RecordingIntents.swift
//  EchoAssist
//
//  App Intents that start and stop captioning from outside the app: the
//  Live Activity's Stop button and the Control Center / Action button
//  control. Compiled into both targets so the widget extension can show
//  them, but both are `LiveActivityIntent`s, which iOS always performs in
//  the app's process — where the app has filled in the handlers below at
//  launch.
//

import AppIntents
import Foundation

/// Set by the app at launch. The intents can't reach `RecordingSession`
/// directly, because this file is also compiled into the widget extension.
@MainActor
enum RecordingIntentHandlers {
    static var start: (() async throws -> Void)?
    static var stop: (() async -> Void)?
}

struct StopCaptioningIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Captioning"
    static let description = IntentDescription("Stops live captions and saves the transcript.")

    @MainActor
    func perform() async throws -> some IntentResult {
        await RecordingIntentHandlers.stop?()
        return .result()
    }
}

/// Starts captioning without opening the app. As an `AudioRecordingIntent`
/// it may start the microphone from the background, on the condition that
/// it starts a Live Activity before returning — which a successful start
/// always does.
struct StartCaptioningIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Captioning"
    static let description = IntentDescription("Starts live captions in EchoAssist.")

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let start = RecordingIntentHandlers.start else {
            throw CaptioningIntentError.unavailable
        }
        try await start()
        return .result()
    }
}

enum CaptioningIntentError: Error, CustomLocalizedStringResourceConvertible {
    case unavailable
    case couldNotStart(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .unavailable: return "EchoAssist couldn't start captioning. Open the app and try again."
        case .couldNotStart(let reason): return "\(reason)"
        }
    }
}
