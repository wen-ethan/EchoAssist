//
//  Recording.swift
//  EchoAssist
//
//  The on-device model for a saved recording (title, AI summary, audio, transcript).
//

import Foundation

/// A saved recording persisted in the on-device database.
struct Recording: Identifiable, Hashable, Codable {
    /// Where a recording's transcript came from.
    enum Origin: Hashable, Codable {
        /// Captioned live from the microphone.
        case live
        /// Transcribed from an audio or video file the user imported. Only
        /// the file's name is kept, for display — the audio itself is
        /// deleted once it has been transcribed.
        case imported(fileName: String)
    }

    let id: UUID
    var title: String
    /// AI-generated summary of the recording.
    var summary: String
    /// Speaker-attributed transcript.
    var transcript: [SpeakerLine]
    /// Filename of the audio recording within the Documents directory, if captured.
    var audioFileName: String?
    var date: Date
    /// BCP-47 code of the language the transcript is in, e.g. "en". The
    /// translate menu shows it as "None (<language>)" and never offers it as
    /// a target.
    var sourceLanguage: String
    var origin: Origin
    /// Length of the audio that was transcribed, when known. Recordings
    /// saved before 2.0 don't have one.
    var duration: TimeInterval?
    /// Finished translations of the transcript, keyed by language code. Each
    /// array lines up with `transcript` index for index; speaker names are
    /// never translated.
    var savedTranslations: [String: [String]]?
    /// Finished translations of `summary`, keyed by language code.
    var savedSummaryTranslations: [String: String]?

    init(
        id: UUID = UUID(),
        title: String,
        summary: String,
        transcript: [SpeakerLine] = [],
        audioFileName: String? = nil,
        date: Date = .now,
        sourceLanguage: String = Recording.defaultSourceLanguage,
        origin: Origin = .live,
        duration: TimeInterval? = nil,
        savedTranslations: [String: [String]]? = nil,
        savedSummaryTranslations: [String: String]? = nil
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.transcript = transcript
        self.audioFileName = audioFileName
        self.date = date
        self.sourceLanguage = sourceLanguage
        self.origin = origin
        self.duration = duration
        self.savedTranslations = savedTranslations
        self.savedSummaryTranslations = savedSummaryTranslations
    }

    /// Every recording made before 2.0 was captioned in English.
    static let defaultSourceLanguage = "en"

    /// Shown as the summary until the on-device model has written one.
    static let summaryPlaceholder = "Generating summary…"

    /// Plain-text export: title, summary, and the full transcript.
    var exportText: String {
        var lines = [title, "", summary, ""]
        lines += transcript.map { "\($0.speaker): \($0.text)" }
        return lines.joined(separator: "\n")
    }

    var isImported: Bool {
        if case .imported = origin { return true }
        return false
    }

    // MARK: - Codable

    private enum CodingKeys: String, CodingKey {
        case id, title, summary, transcript, audioFileName, date
        case sourceLanguage, origin, duration, savedTranslations, savedSummaryTranslations
    }

    /// Fields added in 2.0 are read with defaults, so a `recordings.json`
    /// written by 1.x still loads. Encoding stays synthesized.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        summary = try container.decode(String.self, forKey: .summary)
        transcript = try container.decode([SpeakerLine].self, forKey: .transcript)
        audioFileName = try container.decodeIfPresent(String.self, forKey: .audioFileName)
        date = try container.decode(Date.self, forKey: .date)
        sourceLanguage =
            try container.decodeIfPresent(String.self, forKey: .sourceLanguage)
            ?? Self.defaultSourceLanguage
        origin = try container.decodeIfPresent(Origin.self, forKey: .origin) ?? .live
        duration = try container.decodeIfPresent(TimeInterval.self, forKey: .duration)
        savedTranslations = try container.decodeIfPresent(
            [String: [String]].self, forKey: .savedTranslations)
        savedSummaryTranslations = try container.decodeIfPresent(
            [String: String].self, forKey: .savedSummaryTranslations)
    }
}

extension Recording {
    /// Seed content used the first time the app launches: a friendly onboarding note.
    static let samples: [Recording] = [
        Recording(
            title: "Welcome to EchoAssist 👋",
            summary: "Tap Recording to start live captions. When you stop, your transcript is saved here automatically.",
            transcript: [
                SpeakerLine(
                    speaker: "EchoAssist",
                    text: "Welcome! EchoAssist turns speech into live captions and keeps a searchable transcript of every session."
                ),
                SpeakerLine(
                    speaker: "Getting started",
                    text: "Open the Recording tab and tap Start. When you tap Stop, the transcript is saved to Past Recordings automatically."
                ),
                SpeakerLine(
                    speaker: "Tips",
                    text: "Open any recording to rename it, share the text, or delete it from the menu in the top-right corner."
                ),
            ]
        ),
    ]
}
