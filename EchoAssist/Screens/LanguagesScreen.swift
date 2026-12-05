//
//  LanguagesScreen.swift
//  EchoAssist
//
//  Settings → Languages: the language you usually speak, and which
//  languages are turned on for captions and translation, in the order
//  you rank them. Turning one on downloads what it needs; iOS's caption
//  limit goes to the top of the list.
//
//  Caption downloads need no prompt. Translation downloads come through
//  `.translationTask`, one system prompt per language, so they run through a
//  small queue one at a time — the same way the 1.x Translation page did.
//

import Speech
import SwiftUI
import Translation

struct LanguagesScreen: View {
    @Bindable private var center = LanguageCenter.shared

    /// The translation download in flight, and the ones waiting behind it.
    @State private var activeTranslation: AppLanguage?
    @State private var translationQueue: [AppLanguage] = []
    @State private var downloadConfig: TranslationSession.Configuration?
    @State private var downloadError: String?

    var body: some View {
        List {
            speakingSection
            enabledSection
            otherSection
        }
        .listStyle(.insetGrouped)
        .animation(.default, value: center.enabledCodes)
        .scrollContentBackground(.hidden)
        .background(EchoPalette.surface.ignoresSafeArea())
        .navigationTitle("Languages")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Rows can be dragged anytime; Edit shows the handles so
            // ranking is discoverable.
            EditButton()
                .tint(EchoPalette.primary)
        }
        // Downloads can finish, or be removed in the system Settings app,
        // while this page is closed, so re-read on every appearance.
        .task { await center.refresh() }
        .onChange(of: center.defaultLanguageCode) { _, code in
            // A language picked here should be ready to record in.
            download(AppLanguage.forCode(code))
            Task { await center.refresh() }
        }
        .translationTask(downloadConfig) { session in
            await prepare(with: session)
        }
        .alert(
            "Download Failed",
            isPresented: Binding(
                get: { downloadError != nil },
                set: { if !$0 { downloadError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(downloadError ?? "")
        }
    }

    // MARK: - Speaking language

    private var speakingSection: some View {
        Section {
            Picker("I Usually Speak", selection: $center.defaultLanguageCode) {
                ForEach(center.enabledLanguages.filter { center.speechStatus(for: $0) != .unsupported }) {
                    language in
                    Text(language.name).tag(language.code)
                }
            }
            .tint(EchoPalette.primary)
        } footer: {
            Text(
                "Recordings and imports start in this language. You can switch before each "
                    + "recording, and the last one you pick is remembered."
            )
        }
        .listRowBackground(EchoPalette.fillSecondary)
    }

    // MARK: - Language lists

    /// The languages in use, with what each still needs. Turning one off
    /// moves it down to `otherSection`.
    private var enabledSection: some View {
        Section {
            ForEach(center.enabledLanguages) { language in
                LanguageRow(
                    language: language,
                    isDefault: language.code == center.defaultLanguageCode,
                    isPreparingTranslation: activeTranslation == language,
                    showsStatus: true,
                    isEnabled: enabledBinding(for: language)
                )
            }
            .onMove { source, destination in
                center.moveEnabled(fromOffsets: source, toOffset: destination)
                Task {
                    await center.refresh()
                    downloadMissingCaptions()
                }
            }

            if hasMissingDownloads && activeTranslation == nil {
                Button {
                    downloadMissing()
                } label: {
                    Label("Download Missing Languages", systemImage: "arrow.down.circle")
                        .foregroundStyle(EchoPalette.primary)
                }
            }
        } header: {
            Text("Turned On")
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text(
                    "Offered when you record, import and translate, in this order. Drag to "
                        + "rank them. Everything runs on your iPhone."
                )
                if hasMissingDownloads && activeTranslation == nil {
                    Text("iOS asks you to confirm each translation language before it downloads.")
                }
                if center.supportsFastTranslation {
                    Text(
                        "Low-latency translation means live captions translate with the "
                            + "on-device model built for speed, so the translation keeps up with "
                            + "the speaker. It comes with each language's translation download."
                    )
                }
                if center.hasCaptionLimitReached {
                    Text(
                        "iOS lets EchoAssist keep captions in up to "
                            + "\(AssetInventory.maximumReservedLocales) languages besides English, "
                            + "so the highest ones in this list get them. Drag a language up to "
                            + "caption in it. Translation isn't affected."
                    )
                }
            }
        }
        .listRowBackground(EchoPalette.fillSecondary)
    }

    private var otherSection: some View {
        Section {
            ForEach(AppLanguage.catalog.filter { !center.enabledCodes.contains($0.code) }) { language in
                LanguageRow(
                    language: language,
                    isDefault: false,
                    isPreparingTranslation: false,
                    showsStatus: false,
                    isEnabled: enabledBinding(for: language)
                )
            }
        } header: {
            Text("More Languages")
        } footer: {
            Text(
                "Language downloads belong to iOS and are shared with other apps. Translation "
                    + "languages can be removed in Settings → Apps → Translate."
            )
        }
        .listRowBackground(EchoPalette.fillSecondary)
    }

    /// English and the language you usually speak can't be turned off.
    private func enabledBinding(for language: AppLanguage) -> Binding<Bool> {
        Binding(
            get: { center.enabledCodes.contains(language.code) },
            set: { isOn in
                if isOn {
                    center.enabledCodes.insert(language.code)
                    download(language)
                } else if language.code != "en", language.code != center.defaultLanguageCode {
                    center.enabledCodes.remove(language.code)
                    // Frees its caption slot for another language.
                    Task { await center.refresh() }
                }
            }
        )
    }

    private var hasMissingDownloads: Bool {
        center.enabledLanguages.contains { needsDownload($0) }
    }

    private func needsDownload(_ language: AppLanguage) -> Bool {
        center.speechStatus(for: language) == .downloadable
            || center.translationStatus(for: language) == .downloadable
    }

    // MARK: - Downloads

    /// Captions only, since they need no prompt: for languages that just
    /// moved up into a caption slot.
    private func downloadMissingCaptions() {
        for language in center.enabledLanguages
        where center.speechStatus(for: language) == .downloadable {
            download(language)
        }
    }

    private func downloadMissing() {
        for language in center.enabledLanguages where needsDownload(language) {
            download(language)
        }
    }

    /// Starts whatever the language still needs: captions right away,
    /// translation through the prompt queue.
    private func download(_ language: AppLanguage) {
        if center.speechStatus(for: language) == .downloadable {
            Task {
                do {
                    try await center.downloadSpeech(for: language)
                } catch {
                    downloadError =
                        error is CaptionSlots.LimitError
                        ? error.localizedDescription
                        : "\(language.name) captions: \(error.localizedDescription)"
                }
            }
        }
        if center.translationStatus(for: language) == .downloadable,
            language != activeTranslation, !translationQueue.contains(language)
        {
            translationQueue.append(language)
            startNextTranslationIfIdle()
        }
    }

    private func startNextTranslationIfIdle() {
        guard activeTranslation == nil, !translationQueue.isEmpty else { return }
        let next = translationQueue.removeFirst()
        activeTranslation = next
        let source = AppLanguage.forCode(center.defaultLanguageCode).translationLanguage
        let config = TranslationSession.Configuration(source: source, target: next.translationLanguage)
        if downloadConfig == config {
            // The same pair as last time only re-runs if invalidated.
            downloadConfig?.invalidate()
        } else {
            downloadConfig = config
        }
    }

    /// Downloads the active language's translation assets, if the user
    /// accepts the system prompt, then moves the queue along.
    private func prepare(with session: TranslationSession) async {
        do {
            try await session.prepareTranslation()
        } catch {
            downloadError = error.localizedDescription
            // One failure usually means the rest would fail the same way
            // (offline, or the prompt was declined), so stop here.
            translationQueue.removeAll()
        }
        if let activeTranslation { await center.refreshTranslation(activeTranslation) }
        activeTranslation = nil
        startNextTranslationIfIdle()
    }
}

/// One language: its name, its on/off switch, and — once it's on — a short
/// line saying what it still needs. Only problems are named; a language
/// with nothing left to do just says it's ready.
private struct LanguageRow: View {
    let language: AppLanguage
    let isDefault: Bool
    let isPreparingTranslation: Bool
    let showsStatus: Bool
    @Binding var isEnabled: Bool

    private let center = LanguageCenter.shared

    var body: some View {
        Toggle(isOn: $isEnabled) {
            VStack(alignment: .leading, spacing: 2) {
                Text(language.name)
                    .foregroundStyle(EchoPalette.textPrimary)
                if showsStatus {
                    Text(statusLine)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .tint(EchoPalette.primary)
        .disabled(language.code == "en" || isDefault)
    }

    private var statusLine: String {
        var parts: [String] = []
        if isDefault { parts.append("Your language") }

        let captions = center.speechStatus(for: language)
        // The default language is the source, so it has no translation of
        // its own to report.
        let translation: LanguageCenter.Status =
            isDefault ? .installed : (isPreparingTranslation ? .downloading : center.translationStatus(for: language))

        if captions == .unknown || translation == .unknown {
            parts.append("Checking…")
        } else if captions == .downloading || translation == .downloading {
            parts.append("Downloading…")
        } else {
            let captionsOK = captions == .installed
            let translationOK = translation == .installed
            switch (captions, translation) {
            case _ where captionsOK && translationOK:
                parts.append("Ready")
                if center.hasFastTranslation(for: language) {
                    parts.append("Low-latency translation")
                }
            case (.unsupported, _) where translationOK:
                parts.append("Translation only")
                if center.hasFastTranslation(for: language) {
                    parts.append("Low-latency")
                }
            case (.limitReached, _) where translationOK:
                parts.append("Translation only · Caption limit reached")
            default:
                if captions == .downloadable || translation == .downloadable {
                    parts.append("Needs a download")
                }
                if captions == .limitReached { parts.append("Caption limit reached") }
                if captions == .unsupported && translation == .unsupported {
                    parts.append("Not available on this device")
                } else if translation == .unsupported {
                    parts.append("No translation")
                }
            }
        }
        return parts.joined(separator: " · ")
    }
}

#Preview {
    NavigationStack {
        LanguagesScreen()
    }
}
