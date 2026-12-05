//
//  AudioImport.swift
//  EchoAssist
//
//  Turns an audio or video file into a saved recording, with speaker labels
//  and a summary, the same as a live one.
//
//  The file is copied to a temporary folder, read as 16 kHz mono and fed
//  through the same speech pipeline as live captions — just as fast as the
//  models can go (well over 50× real time) instead of at speaking pace.
//  Streaming the file through keeps memory flat however long it is. The
//  temporary copy is deleted afterwards, whatever happened: EchoAssist never
//  keeps audio.
//
//  Long imports keep going after the person leaves the app, as an iOS 26
//  continued-processing task with system progress UI.
//

import AVFoundation
import BackgroundTasks
import Foundation
import Observation

@MainActor
@Observable
final class ImportCenter {
    struct Job: Equatable {
        let fileName: String
        /// 0…1 through the file's audio.
        var progress: Double = 0
        var isSummarizing = false
    }

    /// The import in progress, if any. One at a time.
    private(set) var current: Job?
    /// Why the last import failed, until it's shown.
    var errorMessage: String?
    /// A file shared into EchoAssist from another app (Files opens the app
    /// with it; Voice Memos and others go through the share extension),
    /// waiting for the Past Recordings screen to ask its language and
    /// import it.
    var sharedFile: URL?

    private let store: RecordingStore
    private let session: RecordingSession
    private var task: Task<Void, Never>?
    private var backgroundTask: BGContinuedProcessingTask?

    private static let backgroundTaskID = "com.echoassist.iosdev.import"
    private var registeredBackgroundTask = false

    init(store: RecordingStore, session: RecordingSession) {
        self.store = store
        self.session = session
    }

    var canImport: Bool {
        current == nil && !session.isListening
    }

    func importFile(at url: URL, language: AppLanguage) {
        guard current == nil else { return }
        guard !session.isListening else {
            errorMessage = RecordingSession.PipelineBusy.recording.localizedDescription
            return
        }
        let fileName = url.lastPathComponent
        current = Job(fileName: fileName)
        beginBackgroundTask(for: fileName)
        task = Task {
            await run(url, language: language)
        }
    }

    func cancel() {
        task?.cancel()
    }

    /// Takes a file another app shared with EchoAssist through the share
    /// sheet.
    func receiveShared(_ url: URL) {
        guard url.isFileURL else { return }
        guard canImport else {
            errorMessage =
                session.isListening
                ? RecordingSession.PipelineBusy.recording.localizedDescription
                : "Another file is still importing. Share this one again once it's done."
            Self.discardIfShared(url)
            return
        }
        sharedFile = url
    }

    /// Picks up a file left by the share extension, if there's one waiting
    /// and nothing else is importing. Returns whether it found one.
    @discardableResult
    func receiveFromShareExtension() -> Bool {
        guard canImport, sharedFile == nil else { return false }
        guard let url = SharedInbox.takeOldest(into: Self.pickupFolder) else { return false }
        sharedFile = url
        return true
    }

    /// Where files from the share extension are moved to while they wait
    /// for their language. Not Documents/Inbox: iOS owns that one and apps
    /// can't write into it.
    private static var pickupFolder: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("Shared Imports", isDirectory: true)
    }

    /// Shared files are copies the app is expected to clean up: iOS hands
    /// one from Files over in the app's Inbox folder, and the share
    /// extension's end up in `pickupFolder`, each in a folder of its own.
    /// Anything else (a file picked with the importer) is left alone.
    static func discardIfShared(_ url: URL) {
        let fileManager = FileManager.default
        let path = url.resolvingSymlinksInPath().path
        let pickup = pickupFolder.resolvingSymlinksInPath().path + "/"
        if path.hasPrefix(pickup) {
            try? fileManager.removeItem(at: url.deletingLastPathComponent())
            return
        }
        let container = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path
        guard path.hasPrefix(container), path.contains("/Inbox/") else { return }
        try? fileManager.removeItem(at: url)
    }

    // MARK: - Work

    private func run(_ source: URL, language: AppLanguage) async {
        let fileName = source.lastPathComponent
        let workFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("import-\(UUID().uuidString)", isDirectory: true)
        var succeeded = false
        defer {
            try? FileManager.default.removeItem(at: workFolder)
            Self.discardIfShared(source)
            finishBackgroundTask(success: succeeded)
            current = nil
            task = nil
            // Another file may have been shared while this one ran.
            receiveFromShareExtension()
        }

        do {
            let copy = try Self.copyIntoWorkFolder(source, folder: workFolder)
            let speechLocale =
                language == .english ? nil : await LanguageCenter.shared.speechLocale(for: language)
            let result = try await session.withIdlePipeline { pipeline in
                try await FileTranscriber.transcribe(
                    copy, language: language, speechLocale: speechLocale, with: pipeline
                ) { progress in
                    Task { @MainActor in
                        self.reportProgress(progress)
                    }
                }
            }
            guard !result.lines.isEmpty else {
                errorMessage = "No speech was found in “\(fileName)”."
                return
            }
            await save(result, fileName: fileName, language: language)
            succeeded = true
        } catch is CancellationError {
            // Cancelled from the progress row or by iOS; nothing to report.
        } catch {
            errorMessage = "Couldn't import “\(fileName)”: \(error.localizedDescription)"
        }
    }

    private func reportProgress(_ progress: Double) {
        current?.progress = progress
        backgroundTask?.progress.completedUnitCount = Int64(progress * 100)
    }

    private func save(_ result: FileTranscriber.Result, fileName: String, language: AppLanguage) async {
        let title = (fileName as NSString).deletingPathExtension
        var recording = Recording(
            title: title.isEmpty ? fileName : title,
            summary: TranscriptSummarizer.snippet(for: result.lines),
            transcript: result.lines,
            date: result.recordedAt ?? .now,
            sourceLanguage: language.code,
            origin: .imported(fileName: fileName),
            duration: result.duration
        )
        if TranscriptSummarizer.isAvailable(forLanguage: language.code) {
            current?.isSummarizing = true
            if let summary = try? await TranscriptSummarizer.summarize(
                result.lines, languageCode: language.code)
            {
                recording.summary = summary
            }
        }
        store.add(recording)
    }

    /// Copies the picked file somewhere the app owns. Files from the picker
    /// are only readable inside a security-scoped access window, and the
    /// copy lets the import outlive it.
    private static func copyIntoWorkFolder(_ source: URL, folder: URL) throws -> URL {
        let accessing = source.startAccessingSecurityScopedResource()
        defer {
            if accessing { source.stopAccessingSecurityScopedResource() }
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent(source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: copy)
        return copy
    }

    // MARK: - Continued processing

    /// Asks iOS to keep the import running if the person leaves the app,
    /// with its progress shown by the system. Best effort: if iOS says no,
    /// the import still runs while the app is open.
    private func beginBackgroundTask(for fileName: String) {
        if !registeredBackgroundTask {
            registeredBackgroundTask = true
            BGTaskScheduler.shared.register(
                forTaskWithIdentifier: Self.backgroundTaskID, using: .main
            ) { [weak self] task in
                MainActor.assumeIsolated {
                    guard let task = task as? BGContinuedProcessingTask else {
                        task.setTaskCompleted(success: false)
                        return
                    }
                    self?.attach(task)
                }
            }
        }
        let request = BGContinuedProcessingTaskRequest(
            identifier: Self.backgroundTaskID,
            title: "Transcribing Import",
            subtitle: fileName
        )
        request.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            print("ImportCenter: no continued processing — \(error)")
        }
    }

    private func attach(_ task: BGContinuedProcessingTask) {
        guard current != nil else {
            task.setTaskCompleted(success: false)
            return
        }
        backgroundTask = task
        task.progress.totalUnitCount = 100
        task.progress.completedUnitCount = Int64((current?.progress ?? 0) * 100)
        task.expirationHandler = { [weak self] in
            Task { @MainActor in self?.cancel() }
        }
    }

    private func finishBackgroundTask(success: Bool) {
        backgroundTask?.setTaskCompleted(success: success)
        backgroundTask = nil
    }
}

/// Reads a file's audio and runs it through the caption pipeline.
nonisolated enum FileTranscriber {
    struct Result: Sendable {
        var lines: [SpeakerLine]
        var duration: TimeInterval
        /// When the file says it was recorded (Voice Memos and the Camera
        /// write this), so an import sorts by when the conversation happened.
        var recordedAt: Date?
    }

    enum ImportError: LocalizedError {
        case noAudio
        case unreadable

        var errorDescription: String? {
            switch self {
            case .noAudio: return "The file has no audio track."
            case .unreadable: return "The file's audio couldn't be read."
            }
        }
    }

    /// The pipeline's own input format, so its resampler passes buffers
    /// straight through.
    private static let sampleRate: Double = 16_000

    static func transcribe(
        _ url: URL,
        language: AppLanguage,
        speechLocale: Locale?,
        with pipeline: CaptionPipeline,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> Result {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw ImportError.noAudio
        }
        let recordedAt = try? await asset.load(.creationDate)?.load(.dateValue)

        let reader = try AVAssetReader(asset: asset)
        // The reader resamples and mixes down to the models' 16 kHz mono.
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
        guard reader.canAdd(output) else { throw ImportError.unreadable }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? ImportError.unreadable }
        defer { reader.cancelReading() }

        // Closed blocks arrive through the pipeline's handler; an AsyncStream
        // keeps them in order while the file is still being fed in.
        let (blocks, blockSink) = AsyncStream<SpeakerLine>.makeStream()
        let collector = Task {
            var lines: [SpeakerLine] = []
            for await block in blocks { lines.append(block) }
            return lines
        }
        try await pipeline.resetSession(language: language, speechLocale: speechLocale)
        await pipeline.setHandlers(live: { _, _ in }, blockClosed: { blockSink.yield($0) })

        var secondsRead = 0.0
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let buffer = pcmBuffer(from: sample) else { continue }
            await pipeline.ingest(buffer)
            secondsRead += Double(buffer.frameLength) / sampleRate
            if duration > 0 {
                progress(min(secondsRead / duration, 1))
            }
        }
        if reader.status == .failed {
            throw reader.error ?? ImportError.unreadable
        }

        let finalBlocks = await pipeline.finishSession()
        blockSink.finish()
        let lines = await collector.value + finalBlocks
        return Result(lines: lines, duration: duration.isFinite ? duration : secondsRead, recordedAt: recordedAt)
    }

    /// Copies one reader sample buffer (16 kHz mono Float32) into the
    /// AVAudioPCMBuffer the pipeline takes.
    private static func pcmBuffer(from sample: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { return nil }
        let byteCount = CMBlockBufferGetDataLength(block)
        let frameCount = byteCount / MemoryLayout<Float>.size
        guard
            frameCount > 0,
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1,
                interleaved: false),
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)),
            let channel = buffer.floatChannelData?[0]
        else { return nil }
        let status = CMBlockBufferCopyDataBytes(
            block, atOffset: 0, dataLength: frameCount * MemoryLayout<Float>.size,
            destination: channel)
        guard status == kCMBlockBufferNoErr else { return nil }
        buffer.frameLength = AVAudioFrameCount(frameCount)
        return buffer
    }
}
