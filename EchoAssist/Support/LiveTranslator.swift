//
//  LiveTranslator.swift
//  EchoAssist
//
//  Translates captions while they're being spoken.
//
//  Translation works a sentence at a time. A monologue stays one growing
//  caption block, so waiting for the block to close would leave the
//  translation far behind; instead each *finished* sentence of the open
//  block is translated as soon as its closing punctuation arrives, and the
//  unfinished tail is shown in the original until it's done. When a block
//  closes, its sentences are already translated, so it costs nothing extra.
//
//  Only language pairs already installed are offered: a download prompt in
//  the middle of a conversation would be the worst possible moment.
//

import Foundation
import NaturalLanguage
import Observation
import Translation

/// How translated captions are laid out on the recording screen.
enum LiveTranslationDisplay: String, CaseIterable, Identifiable {
    case translationOnly
    case both

    static let key = "liveTranslationDisplay"

    var id: Self { self }

    var label: String {
        switch self {
        case .translationOnly: return "Translation Only"
        case .both: return "Original and Translation"
        }
    }
}

@MainActor
@Observable
final class LiveTranslator {
    /// The language captions are being translated into, or nil when off.
    private(set) var target: AppLanguage?
    private var source: AppLanguage = .english
    private var session: TranslationSession?

    /// Sentence → translation, for this recording.
    private var cache: [String: String] = [:]
    private var queue: [String] = []
    private var queued: Set<String> = []
    private var pump: Task<Void, Never>?

    var isActive: Bool { target != nil }

    // MARK: - Turning on and off

    /// Starts translating from `source` into `target`. Returns false if the
    /// pair isn't installed, in which case translation stays off.
    func start(from source: AppLanguage, to target: AppLanguage) async -> Bool {
        stop()
        for session in Self.candidateSessions(from: source, to: target)
        where await Self.canTranslate(with: session) {
            self.session = session
            self.source = source
            self.target = target
            return true
        }
        return false
    }

    /// The low-latency strategy first (iOS 26.4+, the traditional on-device
    /// models), then the default one, which may use Apple Intelligence
    /// models. Either can report not ready for a pair the Languages screen
    /// shows as downloaded, so both are tried.
    private static func candidateSessions(
        from source: AppLanguage, to target: AppLanguage
    ) -> [TranslationSession] {
        let standard = TranslationSession(
            installedSource: source.translationLanguage, target: target.translationLanguage)
        if #available(iOS 26.4, *) {
            let fast = TranslationSession(
                installedSource: source.translationLanguage,
                target: target.translationLanguage,
                preferredStrategy: .lowLatency)
            return [fast, standard]
        }
        return [standard]
    }

    /// `isReady` can say no for a pair that translates fine, so a short
    /// test translation has the last word. It also loads the model, so the
    /// first caption doesn't wait for it.
    private static func canTranslate(with session: TranslationSession) async -> Bool {
        if await session.isReady { return true }
        return (try? await session.translate("OK")) != nil
    }

    func stop() {
        pump?.cancel()
        pump = nil
        session?.cancel()
        session = nil
        target = nil
        cache.removeAll()
        queue.removeAll()
        queued.removeAll()
    }

    // MARK: - Feeding text

    /// Queues the sentences of a closed block, all of them, finished or not.
    func blockClosed(_ text: String) {
        enqueue(Self.sentences(in: text, language: source))
    }

    /// Queues the open block's finished sentences.
    func openBlockChanged(_ text: String) {
        enqueue(Self.finishedSentences(in: text, language: source))
    }

    // MARK: - Reading translations

    /// A closed block's translation, once every sentence in it is done.
    func translation(ofBlock text: String) -> String? {
        guard isActive else { return nil }
        let sentences = Self.sentences(in: text, language: source)
        let translated = sentences.compactMap { cache[$0] }
        guard !sentences.isEmpty, translated.count == sentences.count else { return nil }
        return translated.joined(separator: separator)
    }

    /// The open block split for display: the translation of its leading
    /// finished sentences, and the original text that hasn't been translated
    /// yet.
    func openBlockParts(_ text: String) -> (translated: String, untranslated: String) {
        guard isActive else { return ("", text) }
        var translated: [String] = []
        var remaining: [String] = []
        for sentence in Self.sentences(in: text, language: source) {
            if remaining.isEmpty, let done = cache[sentence] {
                translated.append(done)
            } else {
                remaining.append(sentence)
            }
        }
        return (
            translated.joined(separator: separator),
            remaining.joined(separator: source.usesSpaces ? " " : "")
        )
    }

    /// Waits for queued sentences to finish, up to `limit`, so a recording
    /// stopped mid-sentence can still be saved translated.
    func waitUntilIdle(limit: Duration = .seconds(5)) async {
        let deadline = ContinuousClock.now + limit
        while pump != nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private var separator: String {
        (target?.usesSpaces ?? true) ? " " : ""
    }

    // MARK: - Work

    private func enqueue(_ sentences: [String]) {
        guard session != nil else { return }
        for sentence in sentences where cache[sentence] == nil && !queued.contains(sentence) {
            queued.insert(sentence)
            queue.append(sentence)
        }
        startPumpIfIdle()
    }

    /// Translates queued sentences one at a time, oldest first.
    private func startPumpIfIdle() {
        guard pump == nil, !queue.isEmpty, let session else { return }
        pump = Task { [weak self] in
            while let self, !Task.isCancelled, !self.queue.isEmpty {
                let sentence = self.queue.removeFirst()
                if let response = try? await session.translate(sentence) {
                    self.cache[sentence] = response.targetText
                }
                self.queued.remove(sentence)
            }
            self?.pump = nil
        }
    }

    // MARK: - Sentences

    static func sentences(in text: String, language: AppLanguage) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        tokenizer.setLanguage(NLLanguage(rawValue: language.code))
        var sentences: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let sentence = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { sentences.append(sentence) }
            return true
        }
        return sentences
    }

    /// Sentences that have their closing punctuation — the last sentence of
    /// a block still being spoken usually doesn't yet.
    static func finishedSentences(in text: String, language: AppLanguage) -> [String] {
        var sentences = sentences(in: text, language: language)
        if let last = sentences.last, !isFinished(last) {
            sentences.removeLast()
        }
        return sentences
    }

    private static let terminators: Set<Character> = [".", "!", "?", "。", "！", "？", "…", "؟", "।"]

    private static func isFinished(_ sentence: String) -> Bool {
        let trimmed = sentence.trimmingCharacters(in: CharacterSet(charactersIn: "\"'”’)»」』 "))
        return trimmed.last.map(terminators.contains) ?? false
    }
}
