//
//  LanguagesScreen.swift
//  EchoAssist
//
//  Settings → Languages: the language you usually speak, and which
//  languages are turned on for captions and translation. Turning one on
//  downloads what it needs.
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
            languagesSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(EchoPalette.surface.ignoresSafeArea())
        .navigationTitle("Languages")
        .navigationBarTitleDisplayMode(.inline)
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

    // MARK: - Language list

    private var languagesSection: some View {
        Section {
            ForEach(AppLanguage.catalog) { language in
                LanguageRow(
                    language: language,
                    isDefault: language.code == center.defaultLanguageCode,
                    isPreparingTranslation: activeTranslation == language,
                    isEnabled: enabledBinding(for: language)
                )
            }
        } header: {
            Text(
                "Turn on the languages you speak or read. They're offered when you record, "
                    + "import and translate. Captions and translation run on your phone, so "
                    + "nothing is uploaded."
            )
            .textCase(nil)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.bottom, 4)
        } footer: {
            VStack(alignment: .leading, spacing: 16) {
                if hasMissingDownloads && activeTranslation == nil {
                    Button {
                        downloadMissing()
                    } label: {
                        Label("Download for Turned-On Languages", systemImage: "arrow.down.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .tint(EchoPalette.primaryFill)

                    Text("iOS asks you to confirm each translation language before it downloads.")
                }

                if center.hasCaptionLimitReached {
                    Text(
                        "iOS lets EchoAssist keep captions in up to "
                            + "\(AssetInventory.maximumReservedLocales) languages besides English. "
                            + "To caption in another, turn one of those off. Translation isn't "
                            + "affected."
                    )
                }

                Text(
                    "Language downloads belong to iOS and are shared with other apps, so "
                        + "EchoAssist can't delete them. Translation languages can be removed in "
                        + "Settings → Apps → Translate → Downloaded Languages."
                )
            }
            .padding(.top, 8)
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

/// One language: its name, what's ready for it, and its on/off switch.
private struct LanguageRow: View {
    let language: AppLanguage
    let isDefault: Bool
    let isPreparingTranslation: Bool
    @Binding var isEnabled: Bool

    private let center = LanguageCenter.shared

    var body: some View {
        Toggle(isOn: $isEnabled) {
            VStack(alignment: .leading, spacing: 3) {
                Text(language.name)
                    .foregroundStyle(EchoPalette.textPrimary)
                Text(statusLine)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .tint(EchoPalette.primary)
        .disabled(language.code == "en" || isDefault)
    }

    private var statusLine: String {
        let captions: String
        switch center.speechStatus(for: language) {
        case .installed: captions = "Captions ready"
        case .downloading: captions = "Captions downloading…"
        case .downloadable: captions = "Captions need a download"
        case .unsupported: captions = "No captions on this device"
        case .limitReached: captions = "Caption limit reached"
        case .unknown: captions = "Checking…"
        }

        if isDefault {
            return "Your language · \(captions)"
        }
        let translation: String
        if isPreparingTranslation {
            translation = "Translation downloading…"
        } else {
            switch center.translationStatus(for: language) {
            case .installed: translation = "Translation ready"
            case .downloading: translation = "Translation downloading…"
            case .downloadable: translation = "Translation needs a download"
            case .unsupported, .limitReached: translation = "No translation"
            case .unknown: translation = "Checking…"
            }
        }
        return "\(captions) · \(translation)"
    }
}

#Preview {
    NavigationStack {
        LanguagesScreen()
    }
}
