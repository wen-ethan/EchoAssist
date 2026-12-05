//
//  AppleSpeechEngine.swift
//  EchoAssist
//
//  Captions for languages other than English, from Apple's on-device
//  SpeechAnalyzer / SpeechTranscriber.
//
//  It stands in for Parakeet inside CaptionPipeline: it takes the same
//  16 kHz samples the diarizer gets, stamped with their position on the
//  session clock, and hands back word timings in the same `TokenTiming` form
//  Parakeet produces. So the TranscriptAssembler — and with it speaker
//  attribution — works unchanged whichever engine heard the words.
//
//  One engine serves one session: a SpeechAnalyzer can't be restarted once
//  it has finished, so CaptionPipeline makes a new one per recording.
//

import AVFAudio
import CoreMedia
import FluidAudio
import Foundation
import Speech

actor AppleSpeechEngine {
    private let transcriber: SpeechTranscriber
    private let analyzer: SpeechAnalyzer
    private let analyzerFormat: AVAudioFormat
    private let converter: AVAudioConverter?
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let inputStream: AsyncStream<AnalyzerInput>
    /// Languages written without spaces get a new word per timed run, since
    /// there is no whitespace to find word starts by.
    private let usesSpaces: Bool
    private var resultsTask: Task<Void, Never>?

    /// Finalized words not yet collected by the pipeline.
    private var tokens: [TokenTiming] = []
    /// The newest not-yet-final text, shown as the captions' lighter tail.
    private(set) var volatileText = ""
    private var samplesFed: Int64 = 0
    /// Held while this engine exists, so re-ranking languages mid-recording
    /// can't release the slot out from under it.
    private let slotKey: String

    private static let sampleRate: Double = 16_000

    enum EngineError: LocalizedError {
        case noAudioFormat

        var errorDescription: String? {
            "Captions in this language aren't available on this device."
        }
    }

    init(locale: Locale, usesSpaces: Bool) async throws {
        // The language needs one of EchoAssist's caption slots to be used,
        // even when its assets are already installed.
        try await CaptionSlots.reserve(locale)
        slotKey = CaptionSlots.key(locale)
        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            // Volatile results show words as they're heard; fast results
            // trade a little accuracy for lower delay, which live captions
            // want.
            reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: [.audioTimeRange]
        )
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        else { throw EngineError.noAudioFormat }

        let source = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate, channels: 1,
            interleaved: false)!
        self.transcriber = transcriber
        self.analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzerFormat = format
        self.converter = source == format ? nil : AVAudioConverter(from: source, to: format)
        self.usesSpaces = usesSpaces
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        inputStream = stream
        input = continuation
        // Last, so a failed init never leaves the slot marked.
        CaptionSlots.markInUse(slotKey)
    }

    func start() async throws {
        try await analyzer.prepareToAnalyze(in: analyzerFormat)
        try await analyzer.start(inputSequence: inputStream)
        let results = transcriber.results
        resultsTask = Task { [weak self] in
            do {
                for try await result in results {
                    await self?.receive(result)
                }
            } catch {
                // The analyzer ended early; whatever was finalized stands.
            }
        }
    }

    /// Feeds 16 kHz mono samples that continue straight on from the last
    /// call, so their time on the analyzer's clock is their sample offset.
    func append(_ samples: [Float]) {
        guard let buffer = Self.makeBuffer(samples) else { return }
        let start = CMTime(value: samplesFed, timescale: CMTimeScale(Self.sampleRate))
        samplesFed += Int64(samples.count)
        guard let converted = convert(buffer) else { return }
        input.yield(AnalyzerInput(buffer: converted, bufferStartTime: start))
    }

    /// Words finalized since the last call.
    func consumeTokens() -> [TokenTiming] {
        defer { tokens.removeAll() }
        return tokens
    }

    /// End of the recording: finalizes everything fed in and returns the
    /// last words.
    func finish() async -> [TokenTiming] {
        input.finish()
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        await resultsTask?.value
        volatileText = ""
        return consumeTokens()
    }

    deinit {
        CaptionSlots.markNotInUse(slotKey)
    }

    func cancel() async {
        input.finish()
        await analyzer.cancelAndFinishNow()
        resultsTask?.cancel()
    }

    // MARK: - Results

    private func receive(_ result: SpeechTranscriber.Result) {
        guard result.isFinal else {
            volatileText = String(result.text.characters)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return
        }
        volatileText = ""
        tokens += Self.tokens(from: result, usesSpaces: usesSpaces)
    }

    /// Turns a final result's attributed text into word tokens. Runs that
    /// carry an audio time range are words (or pieces of them); a token that
    /// starts a word gets the leading space the assembler looks for, and
    /// untimed runs (usually punctuation) continue the word before them.
    static func tokens(from result: SpeechTranscriber.Result, usesSpaces: Bool) -> [TokenTiming] {
        var tokens: [TokenTiming] = []
        let text = result.text
        var lastEnd = result.range.start.seconds
        // The first run of every result starts a new word.
        var atWordBoundary = true

        for run in text.runs {
            let piece = String(text[run.range].characters)
            if piece.allSatisfy(\.isWhitespace) {
                atWordBoundary = true
                continue
            }
            let timeRange = run.audioTimeRange
            let start = timeRange.map { $0.start.seconds } ?? lastEnd
            let end = timeRange.map { $0.end.seconds } ?? lastEnd
            lastEnd = end

            let startsWord =
                atWordBoundary || piece.first?.isWhitespace == true
                || (!usesSpaces && timeRange != nil)
            atWordBoundary = piece.last?.isWhitespace == true

            // A run can hold several words; give each its own token.
            let words = piece.split(whereSeparator: \.isWhitespace)
            for (index, word) in words.enumerated() {
                let newWord = index > 0 || startsWord
                tokens.append(
                    TokenTiming(
                        token: newWord ? " " + word : String(word),
                        tokenId: 0,
                        startTime: start,
                        endTime: end,
                        confidence: 1
                    ))
            }
        }
        return tokens
    }

    // MARK: - Audio

    private func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let converter else { return buffer }
        let ratio = analyzerFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: analyzerFormat, frameCapacity: capacity)
        else { return nil }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, error == nil else { return nil }
        return output
    }

    private static func makeBuffer(_ samples: [Float]) -> AVAudioPCMBuffer? {
        guard
            !samples.isEmpty,
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1,
                interleaved: false),
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
            let channel = buffer.floatChannelData?[0]
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        return buffer
    }
}
