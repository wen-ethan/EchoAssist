//
//  Languages.swift
//  EchoAssist
//
//  The languages EchoAssist can caption and translate, and which of them are
//  ready on this device.
//
//  Two kinds of download are involved, and both belong to iOS rather than to
//  the app:
//  - Captions. English uses EchoAssist's own Parakeet model (see
//    ModelDownloadCenter). Every other language uses Apple's on-device
//    SpeechTranscriber, whose assets iOS downloads on request and shares
//    with other apps.
//  - Translation. Apple's Translation framework, per language pair, shared
//    with the Translate app. Downloading needs a system prompt, which only a
//    view can show (see LanguagesScreen).
//
//  The person picks which languages are *enabled*: those are the ones
//  offered when starting a recording, importing a file, and translating.
//  They also rank them. Menus follow that order, and since iOS caps how
//  many caption languages an app can hold (`CaptionSlots`), the highest
//  ranked ones are the ones that get captions.
//

import Foundation
import Observation
import Speech
import Synchronization
import Translation

/// One language in the catalog.
nonisolated struct AppLanguage: Identifiable, Hashable, Sendable {
    /// Stored on recordings as `Recording.sourceLanguage`. A BCP-47 tag.
    let code: String
    let name: String
    /// Asked of SpeechTranscriber, which maps it to the nearest locale it
    /// supports.
    let speechLocale: Locale
    let translationLanguage: Locale.Language
    /// Whether words are written with spaces between them. Chinese,
    /// Japanese and Thai aren't, so their captions are joined without.
    let usesSpaces: Bool

    var id: String { code }

    init(_ code: String, _ name: String, speech: String, translation: String? = nil, usesSpaces: Bool = true) {
        self.code = code
        self.name = name
        self.speechLocale = Locale(identifier: speech)
        self.translationLanguage = Locale.Language(identifier: translation ?? code)
        self.usesSpaces = usesSpaces
    }

    static let english = AppLanguage("en", "English", speech: "en-US")

    /// Every language EchoAssist knows about. Whether each actually works is
    /// up to the device and is looked up at runtime — iOS adds languages
    /// over time, so the catalog errs on the side of listing more.
    static let catalog: [AppLanguage] = [
        english,
        AppLanguage("es", "Spanish", speech: "es-ES"),
        AppLanguage("fr", "French", speech: "fr-FR"),
        AppLanguage("de", "German", speech: "de-DE"),
        AppLanguage("it", "Italian", speech: "it-IT"),
        AppLanguage("pt", "Portuguese", speech: "pt-BR"),
        AppLanguage("zh-Hans", "Mandarin", speech: "zh-CN", usesSpaces: false),
        AppLanguage("ja", "Japanese", speech: "ja-JP", usesSpaces: false),
        AppLanguage("ko", "Korean", speech: "ko-KR"),
        AppLanguage("ar", "Arabic", speech: "ar-SA"),
        AppLanguage("hi", "Hindi", speech: "hi-IN"),
        AppLanguage("ru", "Russian", speech: "ru-RU"),
        AppLanguage("uk", "Ukrainian", speech: "uk-UA"),
        AppLanguage("vi", "Vietnamese", speech: "vi-VN"),
        AppLanguage("th", "Thai", speech: "th-TH", usesSpaces: false),
        AppLanguage("id", "Indonesian", speech: "id-ID"),
        AppLanguage("tr", "Turkish", speech: "tr-TR"),
        AppLanguage("nl", "Dutch", speech: "nl-NL"),
        AppLanguage("pl", "Polish", speech: "pl-PL"),
    ]

    static func with(code: String) -> AppLanguage? {
        catalog.first { $0.code == code }
    }

    /// The catalog entry for a code, or a stand-in for one that has since
    /// left the catalog, so an old recording can still name its language.
    static func forCode(_ code: String) -> AppLanguage {
        with(code: code) ?? AppLanguage(code, name(for: code), speech: code)
    }

    /// The name for a recording's language code, even one that has since
    /// left the catalog.
    static func name(for code: String) -> String {
        with(code: code)?.name ?? Locale.current.localizedString(forIdentifier: code) ?? code
    }
}

@MainActor
@Observable
final class LanguageCenter {
    static let shared = LanguageCenter()

    enum Status: Equatable {
        /// Ready to use with no network.
        case installed
        /// Supported here, not downloaded yet.
        case downloadable
        case downloading
        /// This device can't do it at all.
        case unsupported
        /// Captions only: supported, but EchoAssist already holds as many
        /// caption languages as iOS allows (see `CaptionSlots`).
        case limitReached
        /// Not looked up yet.
        case unknown
    }

    // MARK: - Preferences

    /// Codes of the languages offered around the app. English is always on.
    var enabledCodes: Set<String> {
        didSet {
            defaults.set(Array(enabledCodes), forKey: Keys.enabled)
            // Newly enabled languages join at the bottom; disabled ones leave.
            rankedCodes = rankedCodes.filter(enabledCodes.contains)
                + AppLanguage.catalog.map(\.code).filter {
                    enabledCodes.contains($0) && !rankedCodes.contains($0)
                }
        }
    }

    /// The enabled languages, most important first. Set by dragging rows on
    /// the Languages screen.
    private(set) var rankedCodes: [String] {
        didSet { defaults.set(rankedCodes, forKey: Keys.ranking) }
    }

    /// The language the person usually speaks: what recordings and imports
    /// start in, and what Settings shows translation readiness from. The
    /// chip on the recording screen changes it too, so it's always the
    /// language last used.
    var defaultLanguageCode: String {
        didSet { defaults.set(defaultLanguageCode, forKey: Keys.defaultLanguage) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let enabled = "enabledLanguages"
        static let defaultLanguage = "defaultSpeakingLanguage"
        static let ranking = "languageRanking"
    }

    /// Before 2.0 the translate menu always offered these, so they start
    /// enabled — nobody upgrading loses a language they had.
    private static let initiallyEnabled: Set<String> = ["en", "es", "fr", "de", "zh-Hans", "ja", "ko"]

    // MARK: - Device state

    private(set) var speechStatuses: [String: Status] = [:]
    /// Translation readiness from `defaultLanguageCode` to each language.
    private(set) var translationStatuses: [String: Status] = [:]
    /// Translation readiness by pair, "source>target", for the translate
    /// menu, which works from each recording's own language.
    private var pairStatuses: [String: Status] = [:]
    /// The locale SpeechTranscriber settled on for each language.
    private var resolvedSpeechLocales: [String: Locale] = [:]
    /// Caption locales EchoAssist holds a slot for, by `CaptionSlots.key`.
    private var reservedSpeechKeys: Set<String> = []
    /// The enabled languages holding one of the limited caption slots: the
    /// highest ranked that iOS can caption, English aside.
    private(set) var captionSlotCodes: Set<String> = []

    private let availability = LanguageAvailability()
    /// The same check for the low-latency strategy (iOS 26.4+): the
    /// traditional on-device models, which live captions prefer for speed.
    /// The default strategy may use Apple Intelligence models instead.
    private let fastAvailability: LanguageAvailability? = {
        if #available(iOS 26.4, *) {
            return LanguageAvailability(preferredStrategy: .lowLatency)
        }
        return nil
    }()
    /// Languages the low-latency strategy can translate into right now,
    /// from `defaultLanguageCode`.
    private(set) var fastTranslationCodes: Set<String> = []

    private init() {
        let stored = defaults.stringArray(forKey: Keys.enabled).map(Set.init) ?? Self.initiallyEnabled
        let enabled = stored.union(["en"])
        let defaultCode = defaults.string(forKey: Keys.defaultLanguage) ?? "en"
        enabledCodes = enabled
        defaultLanguageCode = defaultCode
        // Before ranking existed: the usual language first, then the catalog.
        let saved = defaults.stringArray(forKey: Keys.ranking) ?? [defaultCode]
        let ranked = saved.filter(enabled.contains)
        rankedCodes = ranked
            + AppLanguage.catalog.map(\.code).filter { enabled.contains($0) && !ranked.contains($0) }
    }

    /// Moves enabled languages, as `List.onMove` reports it.
    func moveEnabled(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moving = source.map { rankedCodes[$0] }
        var rest = rankedCodes.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        rest.insert(contentsOf: moving, at: destination - source.count { $0 < destination })
        rankedCodes = rest
    }

    // MARK: - Reading state

    /// The enabled languages in the person's order.
    var enabledLanguages: [AppLanguage] {
        rankedCodes.compactMap(AppLanguage.with(code:))
    }

    func speechStatus(for language: AppLanguage) -> Status {
        // English captions come from EchoAssist's own model, whose download
        // ModelDownloadCenter handles; as a language it's always available.
        if language.code == "en" { return .installed }
        return speechStatuses[language.code] ?? .unknown
    }

    func translationStatus(for language: AppLanguage) -> Status {
        translationStatuses[language.code] ?? .unknown
    }

    /// Whether live captions can translate into this language with the
    /// low-latency strategy.
    func hasFastTranslation(for language: AppLanguage) -> Bool {
        fastTranslationCodes.contains(language.code)
    }

    /// Whether this iOS has the low-latency strategy at all.
    var supportsFastTranslation: Bool { fastAvailability != nil }

    /// Enabled languages with captions ready — what a recording or an import
    /// can be in.
    var captionLanguages: [AppLanguage] {
        enabledLanguages.filter { speechStatus(for: $0) == .installed }
    }

    /// What a transcript in `source` can be translated into: the enabled
    /// languages, minus `source` itself and any pair iOS can't translate.
    func translationTargets(from source: String) -> [AppLanguage] {
        enabledLanguages.filter { target in
            target.code != source && pairStatuses["\(source)>\(target.code)"] != .unsupported
        }
    }

    func pairStatus(from source: String, to target: String) -> Status {
        pairStatuses["\(source)>\(target)"] ?? .unknown
    }

    /// The language to start a recording or import in: the default, if
    /// it's still enabled and its captions are ready, else English.
    var recordingLanguage: AppLanguage {
        captionLanguages.first { $0.code == defaultLanguageCode } ?? .english
    }

    /// One-line status for the Settings row.
    var overallSummary: String {
        let names = enabledLanguages.map(\.name)
        guard names.count > 1 else { return "English only" }
        if names.count <= 3 { return names.formatted(.list(type: .and)) }
        return "\(names.count) languages"
    }

    // MARK: - Deriving state from iOS

    /// Re-reads every language. Cheap enough for each appearance of the
    /// Languages screen, and needed after downloads or a trip to Settings,
    /// since iOS doesn't say when either changes.
    func refresh() async {
        await assignCaptionSlots()
        let source = AppLanguage.with(code: defaultLanguageCode) ?? .english
        for language in AppLanguage.catalog {
            if language.code != "en" {
                speechStatuses[language.code] = await lookUpSpeech(language)
            }
            translationStatuses[language.code] =
                language.code == source.code
                ? .installed
                : await lookUpTranslation(from: source, to: language)
            await lookUpFastTranslation(from: source, to: language)
        }
    }

    func refreshSpeech(_ language: AppLanguage) async {
        await loadReservations()
        speechStatuses[language.code] = await lookUpSpeech(language)
    }

    /// Whether any turned-on language can't get captions because every
    /// slot is taken.
    var hasCaptionLimitReached: Bool {
        enabledLanguages.contains { speechStatus(for: $0) == .limitReached }
    }

    func refreshTranslation(_ language: AppLanguage) async {
        let source = AppLanguage.with(code: defaultLanguageCode) ?? .english
        translationStatuses[language.code] = await lookUpTranslation(from: source, to: language)
        await lookUpFastTranslation(from: source, to: language)
    }

    /// Looks up every pair from `source` to an enabled language, for the
    /// translate menu.
    func refreshPairs(from source: String) async {
        guard let sourceLanguage = AppLanguage.with(code: source) else { return }
        for target in enabledLanguages where target.code != source {
            pairStatuses["\(source)>\(target.code)"] = await lookUpTranslation(
                from: sourceLanguage, to: target)
        }
    }

    /// The SpeechTranscriber locale for a language, or nil if this device
    /// can't caption it.
    func speechLocale(for language: AppLanguage) async -> Locale? {
        if let resolved = resolvedSpeechLocales[language.code] { return resolved }
        guard SpeechTranscriber.isAvailable,
            let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.speechLocale)
        else { return nil }
        resolvedSpeechLocales[language.code] = locale
        return locale
    }

    private func lookUpSpeech(_ language: AppLanguage) async -> Status {
        guard let locale = await speechLocale(for: language) else { return .unsupported }
        let module = SpeechTranscriber(locale: locale, preset: .transcription)
        let status = await AssetInventory.status(forModules: [module])
        // An enabled language ranked below the slots can't caption here,
        // even if another app installed its assets.
        if status != .unsupported, status != .downloading,
            enabledCodes.contains(language.code), !captionSlotCodes.contains(language.code)
        {
            return .limitReached
        }
        switch status {
        case .installed: return .installed
        case .downloading: return .downloading
        case .supported: return .downloadable
        case .unsupported: return .unsupported
        @unknown default: return .unsupported
        }
    }

    private func loadReservations() async {
        reservedSpeechKeys = Set(await AssetInventory.reservedLocales.map(CaptionSlots.key))
    }

    /// Gives the caption slots to the highest ranked languages iOS can
    /// caption, and releases every other slot EchoAssist holds. Slots
    /// outlive the app, so this is the only way they're ever freed.
    private func assignCaptionSlots() async {
        var codes: Set<String> = []
        var keys: Set<String> = []
        for language in enabledLanguages where language.code != "en" {
            guard keys.count < AssetInventory.maximumReservedLocales else { break }
            if let locale = await speechLocale(for: language) {
                codes.insert(language.code)
                keys.insert(CaptionSlots.key(locale))
            }
        }
        captionSlotCodes = codes
        for locale in await AssetInventory.reservedLocales
        where !keys.contains(CaptionSlots.key(locale)) && !CaptionSlots.isInUse(CaptionSlots.key(locale)) {
            await AssetInventory.release(reservedLocale: locale)
        }
        await loadReservations()
    }

    private func lookUpTranslation(from source: AppLanguage, to target: AppLanguage) async -> Status {
        let status = await availability.status(
            from: source.translationLanguage, to: target.translationLanguage)
        let mapped: Status
        switch status {
        case .installed: mapped = .installed
        case .supported: mapped = .downloadable
        case .unsupported: mapped = .unsupported
        @unknown default: mapped = .unsupported
        }
        pairStatuses["\(source.code)>\(target.code)"] = mapped
        return mapped
    }

    private func lookUpFastTranslation(from source: AppLanguage, to target: AppLanguage) async {
        guard let fastAvailability, source != target else {
            fastTranslationCodes.remove(target.code)
            return
        }
        let status = await fastAvailability.status(
            from: source.translationLanguage, to: target.translationLanguage)
        if status == .installed {
            fastTranslationCodes.insert(target.code)
        } else {
            fastTranslationCodes.remove(target.code)
        }
    }

    // MARK: - Downloads

    /// Downloads a language's caption assets. No prompt: iOS fetches them
    /// in the background and shares them with other apps.
    func downloadSpeech(for language: AppLanguage) async throws {
        guard let locale = await speechLocale(for: language) else { return }
        guard captionSlotCodes.contains(language.code) else { throw CaptionSlots.LimitError() }
        speechStatuses[language.code] = .downloading
        defer { Task { await refreshSpeech(language) } }
        // Taking the slot first turns iOS's "too many allocated locales"
        // into an explanation of the limit.
        try await CaptionSlots.reserve(locale)
        let module = SpeechTranscriber(locale: locale, preset: .transcription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await request.downloadAndInstall()
        }
    }
}

/// iOS lets each app hold caption assets for only a few languages at once
/// (`AssetInventory.maximumReservedLocales`, 5 today). A language needs a
/// slot to be downloaded or used, and keeps it until it's released.
nonisolated enum CaptionSlots {
    static func key(_ locale: Locale) -> String {
        locale.identifier(.bcp47)
    }

    /// Slots a running caption engine is using, by `key`. Never released,
    /// whatever the ranking says, until the engine is gone.
    private static let inUse = Mutex<[String: Int]>([:])

    static func markInUse(_ key: String) {
        inUse.withLock { $0[key, default: 0] += 1 }
    }

    static func markNotInUse(_ key: String) {
        inUse.withLock { counts in
            counts[key] = (counts[key] ?? 1) > 1 ? counts[key]! - 1 : nil
        }
    }

    static func isInUse(_ key: String) -> Bool {
        inUse.withLock { $0[key] != nil }
    }

    /// Takes a slot for `locale`, or does nothing if it already has one.
    static func reserve(_ locale: Locale) async throws {
        do {
            try await AssetInventory.reserve(locale: locale)
        } catch let error as SFSpeechError where error.code == .tooManyAssetLocalesAllocated {
            throw LimitError()
        }
    }

    struct LimitError: LocalizedError {
        var errorDescription: String? {
            "iOS lets EchoAssist keep captions in up to \(AssetInventory.maximumReservedLocales) "
                + "languages besides English: the highest in your list on the Languages screen. "
                + "Drag this one higher to caption in it."
        }
    }
}
