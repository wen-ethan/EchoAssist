//
//  RecordingStore.swift
//  EchoAssist
//
//  On-device database of recordings, persisted as JSON in the Documents directory.
//

import Foundation

/// Loads, stores, and persists the user's recordings on device.
///
/// Recordings are saved as `recordings.json` in the app's Documents directory.
/// Audio files are stored alongside it and referenced by `Recording.audioFileName`.
@MainActor
@Observable
final class RecordingStore {
    private(set) var recordings: [Recording] = []

    private let fileURL: URL
    /// The in-progress recording, rewritten every ~30 s while captioning so a
    /// crash, a force-quit, or iOS ending the app costs at most that much.
    private let draftURL: URL

    init() {
        fileURL = Self.documentsDirectory.appendingPathComponent("recordings.json")
        draftURL = Self.documentsDirectory.appendingPathComponent("recording-draft.json")
        load()
        recoverDraft()
    }

    // MARK: - Loading & saving

    private func load() {
        // Only a missing file means first launch. Seeding the samples over a
        // file that exists but won't decode would write over every recording
        // the person has, so that case keeps a copy of the file instead.
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            recordings = Recording.samples
            save()
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            recordings = try Self.decoder.decode([Recording].self, from: data)
        } catch {
            let stamp = Int(Date.now.timeIntervalSince1970)
            let backupURL = Self.documentsDirectory
                .appendingPathComponent("recordings-unreadable-\(stamp).json")
            try? FileManager.default.copyItem(at: fileURL, to: backupURL)
            print("RecordingStore: couldn't read recordings, kept a copy at \(backupURL.lastPathComponent) — \(error)")
            recordings = []
        }
    }

    private func save() {
        do {
            let data = try Self.encoder.encode(recordings)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            print("RecordingStore: failed to save — \(error)")
        }
    }

    // MARK: - Mutations

    /// Adds a recording (newest first) and persists.
    func add(_ recording: Recording) {
        recordings.insert(recording, at: 0)
        save()
    }

    /// Updates an existing recording in place and persists.
    func update(_ recording: Recording) {
        guard let index = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        recordings[index] = recording
        save()
    }

    /// Removes a recording (and its audio file, if any) and persists.
    func delete(_ recording: Recording) {
        if let url = audioURL(for: recording) {
            try? FileManager.default.removeItem(at: url)
        }
        recordings.removeAll { $0.id == recording.id }
        save()
    }

    // MARK: - Drafts

    /// Writes the in-progress recording to disk. Not added to `recordings`:
    /// a draft only becomes a recording if the session never gets to save
    /// itself (see `recoverDraft`).
    func saveDraft(_ recording: Recording) {
        do {
            let data = try Self.encoder.encode(recording)
            try data.write(to: draftURL, options: .atomic)
        } catch {
            print("RecordingStore: failed to save draft — \(error)")
        }
    }

    /// Called once the session has saved the real recording.
    func discardDraft() {
        try? FileManager.default.removeItem(at: draftURL)
    }

    /// A draft still on disk at launch means the last session ended without
    /// saving — the app crashed, was force-quit, or iOS ended it. Its
    /// transcript is saved as a recording marked "(recovered)".
    private func recoverDraft() {
        guard
            let data = try? Data(contentsOf: draftURL),
            var draft = try? Self.decoder.decode(Recording.self, from: data)
        else {
            discardDraft()
            return
        }
        if !draft.transcript.isEmpty {
            draft.title += " (recovered)"
            draft.summary = TranscriptSummarizer.snippet(for: draft.transcript)
            add(draft)
        }
        discardDraft()
    }

    // MARK: - Lookups

    func recording(id: UUID) -> Recording? {
        recordings.first { $0.id == id }
    }

    /// The on-disk URL for a recording's audio file, if it has one.
    func audioURL(for recording: Recording) -> URL? {
        guard let name = recording.audioFileName else { return nil }
        return Self.documentsDirectory.appendingPathComponent(name)
    }

    // MARK: - Helpers

    private static var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
