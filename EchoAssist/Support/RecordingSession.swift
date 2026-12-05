//
//  RecordingSession.swift
//  EchoAssist
//
//  The one live captioning session for the whole app. It owns the
//  microphone, feeds the speech pipeline (Support/CaptionEngine.swift), and
//  saves the transcript when a recording stops.
//
//  It lives at the app root rather than inside the recording screen so that
//  anything can start or stop a recording — the screen, the Live Activity's
//  Stop button, or the Start Captioning control — and so a recording doesn't
//  depend on any one view staying alive.
//
//  While recording it also:
//  - writes a draft to disk every 30 s, which RecordingStore turns into a
//    "(recovered)" recording if the app dies before it can save;
//  - pauses when another app takes the audio session (a phone call, Siri)
//    and resumes when iOS says it may;
//  - rebuilds the mic tap when the audio route changes (headphones in or
//    out), since AVAudioEngine stops itself whenever the input format does;
//  - keeps the Live Activity in step (LiveActivityController).
//
//  Captioning carries on in the background: the app has the `audio`
//  background mode, and the models run on the CPU and Neural Engine, which
//  iOS allows in the background (the GPU it doesn't).
//

import AVFAudio
import FluidAudio
import Foundation
import Observation
import os
import UIKit

@MainActor
@Observable
final class RecordingSession {
    /// Closed, speaker-attributed transcript blocks.
    private(set) var lines: [SpeakerLine] = []
    /// The speaker block currently growing on screen. Speech keeps appending
    /// here until another speaker talks or a long pause closes it.
    private(set) var openBlock: SpeakerLine?
    /// Words heard but not yet speaker-attributed (the diarizer runs a beat
    /// behind the transcriber); rendered as the open block's lighter tail.
    private(set) var pendingLine = ""
    private(set) var statusMessage = StatusText.ready
    /// True from a successful Start until the stopped recording is saved.
    private(set) var isListening = false
    /// Listening, but the mic is stopped because another app took the audio
    /// session. The recording carries on from where it left off on resume.
    private(set) var isPaused = false
    /// True while the speech models are downloading/compiling after a Start
    /// tap. The Start button is disabled while this is set, and the guard in
    /// `startListening` makes a second tap a no-op regardless.
    private(set) var isPreparingModels = false
    /// True while an imported file is being transcribed. Imports borrow this
    /// session's loaded models rather than loading a second copy, so the two
    /// take turns: Start is locked until the import finishes.
    private(set) var isImporting = false
    /// Goes up by one each time a recording is saved, so a screen can show a
    /// confirmation however the recording was stopped.
    private(set) var saveCount = 0
    /// The language being captioned, fixed for the length of a recording.
    private(set) var language: AppLanguage = .english
    /// Translates captions as they're spoken, when turned on.
    let translator = LiveTranslator()

    var hasTranscript: Bool {
        !lines.isEmpty
    }

    private let store: RecordingStore
    private let audioEngine = AVAudioEngine()
    private let pipeline = CaptionPipeline()
    private let liveActivity = LiveActivityController()
    /// The stop in progress, so `stop()` can wait for the save to finish.
    private var stopTask: Task<Void, Never>?
    private var saveBackgroundTask = UIBackgroundTaskIdentifier.invalid
    private var audioContinuation: AsyncStream<AVAudioPCMBuffer>.Continuation?
    private var audioTask: Task<Void, Never>?
    private var draftTask: Task<Void, Never>?
    private var modelsReady = false
    private var isStopping = false
    /// Speaker of the most recent attributed block, used to detect switches
    /// so a haptic fires only on an actual change of speaker.
    private var lastSpeaker: String?
    /// The recording being made. Every draft reuses this id, so a recovered
    /// draft is the same recording rather than a near-duplicate.
    private var recordingID = UUID()
    private var startedAt: Date?
    private var pausedAt: Date?
    private var pausedTotal: TimeInterval = 0
    private var observers: [NSObjectProtocol] = []

    /// Microphone and audio-session events, for tracking down dropped
    /// words: filter Console.app by the EchoAssist process and category
    /// "Recording".
    private static let log = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "EchoAssist", category: "Recording")

    /// How long the mic stays on after Stop, so a word still being finished
    /// as the button is tapped makes it in.
    private static let stopGrace: Duration = .milliseconds(500)

    /// How often the in-progress transcript is written to disk.
    private static let draftInterval: Duration = .seconds(30)

    private enum StatusText {
        static let ready = "Ready to caption"
        static let listening = "Listening…"
    }

    private enum SessionError: LocalizedError {
        case noMicrophone

        var errorDescription: String? {
            "No microphone input available. Connect a mic and make sure access is granted."
        }
    }

    init(store: RecordingStore) {
        self.store = store
        observeAudioSession()
        LiveActivityController.endLeftovers()
    }

    // MARK: - Intents

    /// Starts captioning for `StartCaptioningIntent`, throwing the reason if
    /// it can't — the intent has to report failure rather than return
    /// quietly.
    func start() async throws {
        guard !isListening else { return }
        await startListening()
        guard isListening else {
            throw CaptioningIntentError.couldNotStart(statusMessage)
        }
    }

    /// Stops and returns once the recording is saved, for the Live
    /// Activity's Stop button — the app may be suspended soon after.
    func stop() async {
        stopListening()
        await stopTask?.value
    }

    // MARK: - Controls

    /// Start when idle, stop when listening. While paused this stops — use
    /// `resume()` to carry on instead.
    func toggleListening() {
        if isListening {
            stopListening()
        } else {
            Task {
                await startListening()
            }
        }
    }

    func stopListening() {
        guard isListening, !isStopping else { return }
        isStopping = true
        endPause()
        draftTask?.cancel()
        draftTask = nil

        statusMessage = "Finishing captions..."
        let micRunning = audioEngine.isRunning
        Self.log.info("Stop tapped (mic running: \(micRunning))")

        // Saving takes a moment after the mic stops; in the background, ask
        // iOS for the time so the app isn't suspended halfway through.
        saveBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Save recording") {
            [weak self] in
            self?.endSaveBackgroundTask()
        }

        // Drain buffered audio and flush the models' tails before saving, so
        // the saved transcript includes the last thing said.
        stopTask = Task {
            if micRunning {
                try? await Task.sleep(for: Self.stopGrace)
            }
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
            audioContinuation?.finish()
            audioContinuation = nil
            await audioTask?.value
            audioTask = nil
            let finalBlocks = await pipeline.finishSession()
            // Let any block-closed hops already queued from the last audio
            // land first, so the final blocks append after them.
            await Task.yield()
            lines.append(contentsOf: finalBlocks)
            openBlock = nil
            pendingLine = ""
            if translator.isActive {
                for block in finalBlocks { translator.blockClosed(block.text) }
                await translator.waitUntilIdle()
            }
            saveRecording()
            liveActivity.end()
            isStopping = false
            isListening = false
            stopTask = nil
            endSaveBackgroundTask()
        }
    }

    private func endSaveBackgroundTask() {
        guard saveBackgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(saveBackgroundTask)
        saveBackgroundTask = .invalid
    }

    /// Restarts the mic after a pause, when iOS didn't resume it by itself
    /// (or the person tapped Resume before it did).
    func resume() {
        guard isListening, isPaused, !isStopping else { return }
        do {
            try configureAudioSession()
            try startEngine()
            endPause()
            statusMessage = StatusText.listening
        } catch {
            statusMessage = "Couldn't resume captioning: \(error.localizedDescription)"
            LiveActivityController.notifyPausedInBackground()
        }
    }

    // MARK: - Live translation

    /// Turns live translation on (into `target`) or off. Can be done before
    /// or during a recording. Returns false if the pair isn't installed.
    @discardableResult
    func setLiveTranslation(_ target: AppLanguage?) async -> Bool {
        guard let target else {
            translator.stop()
            return true
        }
        let source = isListening ? language : LanguageCenter.shared.recordingLanguage
        guard target != source else {
            translator.stop()
            return false
        }
        let started = await translator.start(from: source, to: target)
        if started, isListening {
            // Catch up on what's already been said.
            for line in lines { translator.blockClosed(line.text) }
            if let openBlock { translator.openBlockChanged(openBlock.text) }
        }
        return started
    }

    // MARK: - Imports

    enum PipelineBusy: LocalizedError {
        case recording
        case modelsUnavailable(String)

        var errorDescription: String? {
            switch self {
            case .recording: return "Stop recording before importing a file."
            case .modelsUnavailable(let reason): return reason
            }
        }
    }

    /// Lends the speech pipeline, with its models loaded, to transcribe a
    /// file. Throws if a recording is running or the models aren't there.
    func withIdlePipeline<T>(_ work: (CaptionPipeline) async throws -> T) async throws -> T {
        guard !isListening, !isStopping, !isPreparingModels, !isImporting else {
            throw PipelineBusy.recording
        }
        isImporting = true
        defer { isImporting = false }
        guard await prepareModelsIfNeeded() else {
            let reason = statusMessage
            statusMessage = StatusText.ready
            throw PipelineBusy.modelsUnavailable(reason)
        }
        statusMessage = StatusText.ready
        return try await work(pipeline)
    }

    // MARK: - Starting

    private func startListening() async {
        guard !isListening, !isStopping, !isPreparingModels, !isImporting else { return }

        let canUseMicrophone = await AVAudioApplication.requestRecordPermission()
        guard canUseMicrophone else {
            statusMessage = "Microphone access is off. Enable it in Settings to caption speech."
            return
        }

        await pipeline.setHandlers(
            live: { [weak self] block, pending in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let speaker = block?.speaker, speaker != self.lastSpeaker {
                        // The first speaker of a session isn't a switch.
                        if self.lastSpeaker != nil {
                            Haptics.speakerChanged()
                        }
                        self.lastSpeaker = speaker
                    }
                    self.openBlock = block
                    self.pendingLine = pending
                    if let block {
                        self.translator.openBlockChanged(block.text)
                        let tail = pending.isEmpty ? "" : " \(pending)"
                        self.liveActivity.captionChanged("\(block.speaker): \(block.text)\(tail)")
                    }
                }
            },
            blockClosed: { [weak self] block in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.lines.append(block)
                    self.translator.blockClosed(block.text)
                }
            }
        )

        guard await prepareModelsIfNeeded() else { return }

        let language = LanguageCenter.shared.recordingLanguage
        do {
            let speechLocale =
                language == .english ? nil : await LanguageCenter.shared.speechLocale(for: language)
            try await pipeline.resetSession(language: language, speechLocale: speechLocale)
            self.language = language
            // Live translation carries over between recordings, restarted
            // for this one's language (and turned off if they now match).
            if let target = translator.target {
                var restarted = false
                if target != language {
                    restarted = await translator.start(from: language, to: target)
                }
                if !restarted { translator.stop() }
            }
            try configureAudioSession()
            // A previous transcript may still be on screen if Start comes
            // within a few seconds of the last save.
            clearTranscript()

            let (stream, continuation) = AsyncStream<AVAudioPCMBuffer>.makeStream()
            audioContinuation = continuation
            audioTask = Task { [pipeline] in
                for await buffer in stream {
                    await pipeline.ingest(buffer)
                }
            }

            try startEngine()

            let startedAt = Date.now
            recordingID = UUID()
            self.startedAt = startedAt
            pausedAt = nil
            pausedTotal = 0
            isPaused = false
            isListening = true
            statusMessage = StatusText.listening
            startDraftLoop()
            liveActivity.start(at: startedAt, theme: EchoPalette.theme)
            LiveActivityController.requestQuietNotifications()
        } catch {
            statusMessage =
                error is SessionError
                ? error.localizedDescription
                : "Could not start captioning: \(error.localizedDescription)"
            audioContinuation?.finish()
            audioContinuation = nil
            audioTask = nil
        }
    }

    /// Loads the speech models the first time a session starts. Returns false
    /// (with the reason in `statusMessage`) if captioning can't start.
    private func prepareModelsIfNeeded() async -> Bool {
        guard !modelsReady else { return true }

        let downloads = ModelDownloadCenter.shared
        downloads.refreshFromDisk()
        // Downloads happen up front (via the Download Models button or
        // Settings), never as a side effect of Start — so a session only
        // ever pays the load/compile cost here, not an 800 MB fetch.
        guard downloads.allDownloaded else {
            statusMessage =
                downloads.hasIncompleteDownload
                ? "The model download didn't finish. Resume it to start captioning."
                : "Download the speech models first to start captioning."
            return false
        }
        isPreparingModels = true
        statusMessage = "Preparing speech models…"
        defer { isPreparingModels = false }
        do {
            try await pipeline.prepare { model, progress in
                Task { @MainActor in
                    ModelDownloadCenter.shared.apply(progress, to: model)
                }
            }
            modelsReady = true
            ModelDownloadCenter.shared.noteDownloadsSettled()
            return true
        } catch {
            ModelDownloadCenter.shared.noteDownloadFailed(error.localizedDescription)
            statusMessage = "Could not load speech models: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - Audio

    private func configureAudioSession() throws {
        let audioSession = AVAudioSession.sharedInstance()
        // .playAndRecord (rather than .record with .measurement, which bypasses
        // all input processing) is required for the voice-processing unit that
        // gives the models noise-suppressed, gain-controlled audio.
        try audioSession.setCategory(.playAndRecord, mode: .default, options: [.duckOthers, .defaultToSpeaker])
        try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
    }

    /// Installs the mic tap and starts the engine, feeding the current
    /// session's audio stream. Used for the first start and again after a
    /// pause or a route change — the tap has to be rebuilt each time because
    /// the input format may have changed.
    private func startEngine() throws {
        guard let continuation = audioContinuation else { return }
        let inputNode = audioEngine.inputNode

        // Apple's voice processing (noise suppression, echo cancellation,
        // automatic gain) cleans up the mic feed before it reaches the
        // models. Best effort — unsupported routes just get raw audio.
        if !inputNode.isVoiceProcessingEnabled {
            try? inputNode.setVoiceProcessingEnabled(true)
        }

        // Read the format only after enabling voice processing — it changes it.
        let recordingFormat = inputNode.outputFormat(forBus: 0)

        // A sample rate or channel count of 0 means no usable microphone is
        // available yet (e.g. iOS Simulator, or before the session settles).
        // Installing a tap with such a format crashes AVAudioEngine.
        guard recordingFormat.sampleRate > 0, recordingFormat.channelCount > 0 else {
            throw SessionError.noMicrophone
        }

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: recordingFormat) { buffer, _ in
            continuation.yield(buffer)
        }

        audioEngine.prepare()
        try audioEngine.start()
    }

    // MARK: - Interruptions and route changes

    private func observeAudioSession() {
        let center = NotificationCenter.default

        observers.append(
            center.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: AVAudioSession.sharedInstance(),
                queue: .main
            ) { [weak self] note in
                let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                    .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
                let options = AVAudioSession.InterruptionOptions(
                    rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                MainActor.assumeIsolated {
                    switch type {
                    case .began: self?.interruptionBegan()
                    case .ended: self?.interruptionEnded(shouldResume: options.contains(.shouldResume))
                    default: break
                    }
                }
            })

        observers.append(
            center.addObserver(
                forName: .AVAudioEngineConfigurationChange,
                object: audioEngine,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.engineConfigurationChanged()
                }
            })
    }

    /// iOS has already stopped the engine; record the pause and keep the
    /// pipeline's state, so speaker labels stay the same after resuming.
    private func interruptionBegan() {
        Self.log.notice("Audio session interrupted")
        guard isListening, !isStopping, !isPaused else { return }
        markPaused()
        statusMessage = "Paused while another app uses the microphone."
        store.saveDraft(draftRecording())
    }

    private func interruptionEnded(shouldResume: Bool) {
        Self.log.notice("Audio interruption ended (should resume: \(shouldResume))")
        guard isListening, isPaused else { return }
        if shouldResume {
            resume()
        } else {
            statusMessage = "Paused. Tap Resume to keep captioning."
            LiveActivityController.notifyPausedInBackground()
        }
    }

    /// The engine stops itself when the input changes (headphones plugged in
    /// or pulled out, a Bluetooth mic connecting). Rebuild the tap for the
    /// new format and keep going.
    private func engineConfigurationChanged() {
        Self.log.notice("Audio engine configuration changed; restarting the mic")
        guard isListening, !isPaused, !isStopping else { return }
        do {
            try startEngine()
        } catch {
            Self.log.error("Mic restart failed: \(error.localizedDescription)")
            markPaused()
            statusMessage = "The microphone changed and captioning paused. Tap Resume to continue."
            LiveActivityController.notifyPausedInBackground()
        }
    }

    private func markPaused() {
        isPaused = true
        pausedAt = .now
        liveActivity.paused(elapsed: listeningDuration ?? 0)
    }

    private func endPause() {
        guard let pausedAt else { return }
        pausedTotal += Date.now.timeIntervalSince(pausedAt)
        self.pausedAt = nil
        isPaused = false
        if let startedAt {
            liveActivity.resumed(timerStart: startedAt.addingTimeInterval(pausedTotal))
        }
    }

    // MARK: - Saving

    /// Where an elapsed-time counter should count up from: the start,
    /// moved later by time spent paused. Nil when not recording.
    var timerStart: Date? {
        guard isListening, let startedAt else { return nil }
        return startedAt.addingTimeInterval(pausedTotal)
    }

    /// Listening time so far, while paused; nil otherwise.
    var pausedElapsed: TimeInterval? {
        isPaused ? listeningDuration : nil
    }

    /// Time spent actually listening, leaving out pauses.
    private var listeningDuration: TimeInterval? {
        guard let startedAt else { return nil }
        let pausedNow = pausedAt.map { Date.now.timeIntervalSince($0) } ?? 0
        return max(0, Date.now.timeIntervalSince(startedAt) - pausedTotal - pausedNow)
    }

    /// Saves the captioned lines as a new recording, then clears the
    /// transcript from the screen after a short delay.
    private func saveRecording() {
        defer { store.discardDraft() }
        guard !lines.isEmpty else {
            statusMessage = StatusText.ready
            return
        }

        let canSummarize = TranscriptSummarizer.isAvailable(forLanguage: language.code)
        var recording = Recording(
            id: recordingID,
            title: Date.now.formatted(date: .numeric, time: .shortened),
            summary: canSummarize
                ? Recording.summaryPlaceholder
                : TranscriptSummarizer.snippet(for: lines),
            transcript: lines,
            sourceLanguage: language.code,
            duration: listeningDuration
        )
        // The live translation is saved too, so the recording opens already
        // translated — but only if every line made it.
        if let target = translator.target {
            let translated = lines.compactMap { translator.translation(ofBlock: $0.text) }
            if translated.count == lines.count {
                recording.savedTranslations = [target.code: translated]
            }
        }
        store.add(recording)
        if canSummarize {
            summarize(recording)
        }
        statusMessage = "Saved to Past Recordings."
        saveCount += 1

        // Keep the transcript on screen briefly, then clear it — unless a
        // new recording has started in the meantime.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, !self.isListening, !self.isPreparingModels else { return }
            self.clearTranscript()
        }
    }

    /// Generates the AI summary in the background and swaps it into the
    /// saved recording once it lands. Re-fetches by id so a rename (or
    /// delete) that happened while the model was thinking isn't clobbered.
    private func summarize(_ recording: Recording) {
        Task {
            let summary: String
            do {
                summary = try await TranscriptSummarizer.summarize(
                    recording.transcript, languageCode: recording.sourceLanguage)
            } catch {
                summary = TranscriptSummarizer.snippet(for: recording.transcript)
            }
            guard var latest = store.recording(id: recording.id) else { return }
            latest.summary = summary
            store.update(latest)
        }
    }

    /// The transcript so far, including the block still being spoken.
    private func draftRecording() -> Recording {
        Recording(
            id: recordingID,
            title: (startedAt ?? .now).formatted(date: .numeric, time: .shortened),
            summary: "",
            transcript: lines + (openBlock.map { [$0] } ?? []),
            date: startedAt ?? .now,
            sourceLanguage: language.code,
            duration: listeningDuration
        )
    }

    private func startDraftLoop() {
        draftTask?.cancel()
        draftTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.draftInterval)
                guard !Task.isCancelled, let self, self.isListening else { return }
                self.store.saveDraft(self.draftRecording())
            }
        }
    }

    private func clearTranscript() {
        lines = []
        openBlock = nil
        pendingLine = ""
        lastSpeaker = nil
        statusMessage = isListening ? StatusText.listening : StatusText.ready
    }
}
