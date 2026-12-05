//
//  IndividualRecordingScreen.swift
//  EchoAssist
//
//  Implements the "Individual Recording Screen" from Figma.
//

import SwiftUI
import Translation

struct IndividualRecordingScreen: View {
    @Environment(RecordingStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var recording: Recording
    @State private var searchTerm = ""
    /// Global ordinal (across all transcript lines) of the selected search
    /// match — the one shown highlighted in orange and scrolled to.
    @State private var currentMatchIndex = 0
    /// The translation shown, or nil for the original.
    @State private var target: AppLanguage?
    @State private var translationConfig: TranslationSession.Configuration?
    @State private var isTranslating = false
    @State private var translationError: String?
    @State private var isRenaming = false
    @State private var draftTitle = ""
    @State private var isConfirmingDelete = false
    @State private var isRenamingSpeakers = false

    init(recording: Recording) {
        _recording = State(initialValue: recording)
    }

    private let languages = LanguageCenter.shared

    private var sourceLanguage: AppLanguage {
        AppLanguage.forCode(recording.sourceLanguage)
    }

    /// The transcript in the selected language: the original, or its saved
    /// translation once it lands. Translations are saved on the recording,
    /// so a language is only ever translated once. Only the translated
    /// *text* is kept, positionally matched to `recording.transcript`;
    /// speaker names are read live from the transcript when the lines are
    /// built, so renaming a speaker shows up in every language.
    private var displayedTranscript: [SpeakerLine] {
        guard let target,
              let texts = recording.savedTranslations?[target.code],
              texts.count == recording.transcript.count
        else { return recording.transcript }
        // Keep each line's original id so search scroll targets survive a
        // language switch, and take the speaker from the live transcript.
        return zip(recording.transcript, texts).map { line, text in
            SpeakerLine(id: line.id, speaker: line.speaker, text: text)
        }
    }

    /// The transcript's distinct speakers, in order of first appearance.
    private var speakers: [String] {
        var seen: Set<String> = []
        return recording.transcript.map(\.speaker).filter { seen.insert($0).inserted }
    }

    /// Applies an old-name → new-name mapping across the whole transcript.
    private func renameSpeakers(_ names: [String: String]) {
        for index in recording.transcript.indices {
            let current = recording.transcript[index].speaker
            let new = (names[current] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !new.isEmpty, new != current else { continue }
            recording.transcript[index].speaker = new
        }
        store.update(recording)
    }

    var body: some View {
        ScrollView {
            ScrollViewReader { proxy in
                VStack(alignment: .leading, spacing: 20) {
                    header
                        .padding(.top, 8)

                    SpeakerTranscriptView(
                        lines: displayedTranscript,
                        searchTerm: searchTerm,
                        currentMatch: currentMatchIndex
                    )
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
                .onChange(of: searchTerm) {
                    currentMatchIndex = 0
                    scrollToCurrentMatch(proxy)
                }
                .onChange(of: currentMatchIndex) {
                    scrollToCurrentMatch(proxy)
                }
                .onChange(of: displayedTranscript) {
                    // A translation swapping in re-derives the matches.
                    currentMatchIndex = 0
                }
            }
        }
        // ignoresSafeArea() covers the keyboard region too, so the surface
        // color extends behind the keyboard and it reads as glass floating
        // over the content instead of sitting in a grey slab.
        .background(EchoPalette.surface.ignoresSafeArea())
        .safeAreaBar(edge: .bottom) {
            // While searching, the bottom bar becomes the match navigator —
            // like Safari's find-on-page bar.
            if !searchTerm.isEmpty {
                matchNavigator
            }
        }
        .onChange(of: store.recording(id: recording.id)) { _, saved in
            // Picks up changes made elsewhere — a rename from the list's
            // swipe actions while this is open beside it — so the next save
            // here doesn't put the old title back.
            if let saved, saved != recording { recording = saved }
        }
        .task {
            // Which pairs iOS can translate, so the menu hides the rest.
            await languages.refreshPairs(from: recording.sourceLanguage)
        }
        .onChange(of: target) { _, selected in
            guard let selected, recording.savedTranslations?[selected.code] == nil else { return }
            let targetLanguage = selected.translationLanguage
            if translationConfig?.target == targetLanguage {
                // Same pair as a previous (failed) attempt: a fresh session
                // only starts if the configuration is invalidated.
                translationConfig?.invalidate()
            } else {
                translationConfig = TranslationSession.Configuration(
                    source: sourceLanguage.translationLanguage, target: targetLanguage)
            }
        }
        .translationTask(translationConfig) { session in
            await translateTranscript(with: session)
        }
        .searchable(text: $searchTerm, prompt: "Find in transcript")
        .navigationTitle(recording.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // A plain navigationTitle is single-line and truncates, and
            // renamed recordings are often long. A principal item is the
            // only way to let the title wrap — same approach as the
            // toolbar in CurrentRecordingScreen.
            ToolbarItem(placement: .principal) {
                Text(recording.title)
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(EchoPalette.textPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    // Without this the bar hands the title a single-line-tall
                    // slot and the second line has nowhere to go. Deliberately
                    // no minimumScaleFactor: it makes SwiftUI shrink the text
                    // to fit one line rather than wrap onto a second.
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Sharing is the one thing a user does *with* a finished
            // recording rather than *to* it, and it's the most common
            // action — so it gets its own button instead of hiding a level
            // down in the menu.
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(
                    item: recording.exportText,
                    preview: SharePreview(recording.title)
                ) {
                    Image(systemName: "square.and.arrow.up")
                }
            }

            // What's left is "manage this recording", split so the
            // destructive action can't be hit by muscle memory aimed at a
            // rename directly above it.
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    // Both actions are renames, so the header carries the
                    // verb and the rows only have to say what gets renamed.
                    Section("Rename") {
                        Button {
                            draftTitle = recording.title
                            isRenaming = true
                        } label: {
                            Label("Recording Title", systemImage: "pencil")
                        }

                        Button {
                            isRenamingSpeakers = true
                        } label: {
                            Label("Speaker Names", systemImage: "person.2")
                        }
                        .disabled(speakers.isEmpty)
                    }

                    Section {
                        Button(role: .destructive) {
                            isConfirmingDelete = true
                        } label: {
                            Label("Delete Recording", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                // Attached to the button it came from, so the confirmation
                // points at the ⋯ menu instead of floating at the bottom.
                .confirmationDialog(
                    "Delete this recording?",
                    isPresented: $isConfirmingDelete,
                    titleVisibility: .visible
                ) {
                    Button("Delete", role: .destructive) {
                        // Let the confirmation finish closing, go back to the
                        // list, then delete there, so the card is seen
                        // sliding out — and the confirmation doesn't flash
                        // back during the pop.
                        let deleted = recording
                        isConfirmingDelete = false
                        Task {
                            try? await Task.sleep(for: .milliseconds(300))
                            dismiss()
                            try? await Task.sleep(for: .milliseconds(400))
                            withAnimation(.smooth) {
                                store.delete(deleted)
                            }
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("“\(recording.title)” and its transcript will be removed from this iPhone.")
                }
            }
        }
        .alert("Rename Recording", isPresented: $isRenaming) {
            TextField("Title", text: $draftTitle)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                recording.title = trimmed
                store.update(recording)
            }
        }
        .sheet(isPresented: $isRenamingSpeakers) {
            SpeakerRenameSheet(speakers: speakers, onSave: renameSpeakers)
        }
        .alert(
            "Translation Failed",
            isPresented: Binding(
                get: { translationError != nil },
                set: { if !$0 { translationError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(translationError ?? "")
        }
    }

    /// A card at the top, laid out like the recording screen's: when and
    /// how long on the left, the translate pill on the right, and the
    /// summary underneath.
    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            // One row, like the recording screen: the pill keeps its size
            // and the details give way when space runs out.
            HStack(spacing: 10) {
                detailsLine
                Spacer(minLength: 8)
                translateChip
                    .layoutPriority(1)
            }

            Divider()

            Text(displayedSummary)
                .font(EchoFont.reading(.body))
                .foregroundStyle(
                    recording.summary == Recording.summaryPlaceholder
                        ? Color.secondary : EchoPalette.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(EchoPalette.fillSecondary, in: EchoCard.shape)
    }

    private var detailsLine: some View {
        HStack(spacing: 10) {
            Image(systemName: recording.isImported ? "doc.circle" : "waveform.circle")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(recording.date.formatted(date: .abbreviated, time: .omitted))
                    .font(.headline)
                    .foregroundStyle(EchoPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                // Drops details from the end instead of cutting one off
                // mid-word when the pill leaves less room.
                ViewThatFits(in: .horizontal) {
                    ForEach(subtitleCandidates, id: \.self) { Text($0) }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// Time, length and source, or what's happening while a translation
    /// runs — longest first, each one a detail shorter, ending with the
    /// time alone.
    private var subtitleCandidates: [String] {
        if isTranslating, let target {
            return ["Translating to \(target.name)…", "Translating…"]
        }
        var parts = [recording.date.formatted(date: .omitted, time: .shortened)]
        if let duration = recording.duration, duration >= 1 {
            parts.append(Duration.seconds(duration).formatted(
                .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated,
                       maximumUnitCount: 2)))
        }
        if case .imported(let fileName) = recording.origin {
            parts.append("From \(fileName)")
        } else {
            parts.append(sourceLanguage.name)
        }
        return (1...parts.count).reversed().map {
            parts.prefix($0).joined(separator: " · ")
        }
    }

    private var translateChip: some View {
        TranslationWidget(
            target: $target,
            source: sourceLanguage,
            targets: languages.translationTargets(from: recording.sourceLanguage),
            isTranslating: isTranslating
        )
        .fixedSize()
    }

    /// The line each search match lives on, in match order — element `i` is
    /// the line to scroll to for global match `i`.
    private var matchLineIDs: [UUID] {
        displayedTranscript.flatMap { line in
            Array(repeating: line.id, count: line.text.matchRanges(of: searchTerm).count)
        }
    }

    /// "N of M" readout plus previous/next buttons for stepping through
    /// matches, wrapping around at either end.
    private var matchNavigator: some View {
        HStack(spacing: 0) {
            Text(matchLineIDs.isEmpty
                ? "No matches"
                : "\(currentMatchIndex + 1) of \(matchLineIDs.count)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(matchLineIDs.isEmpty ? Color.secondary : EchoPalette.textPrimary)

            Spacer(minLength: 12)

            Button {
                stepMatch(-1)
            } label: {
                Image(systemName: "chevron.up")
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }

            Button {
                stepMatch(1)
            } label: {
                Image(systemName: "chevron.down")
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
        }
        .font(.system(.body, weight: .semibold))
        .tint(EchoPalette.primary)
        .disabled(matchLineIDs.isEmpty)
        .padding(.leading, 20)
        .padding(.trailing, 4)
        .padding(.vertical, 1)
        .glassEffect()
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
    }

    private func stepMatch(_ delta: Int) {
        let total = matchLineIDs.count
        guard total > 0 else { return }
        currentMatchIndex = (currentMatchIndex + delta + total) % total
    }

    private func scrollToCurrentMatch(_ proxy: ScrollViewProxy) {
        guard currentMatchIndex < matchLineIDs.count else { return }
        withAnimation {
            proxy.scrollTo(matchLineIDs[currentMatchIndex], anchor: .center)
        }
    }

    /// The summary in the selected language, when it has been translated.
    private var displayedSummary: String {
        guard let target, let summary = recording.savedSummaryTranslations?[target.code]
        else { return recording.summary }
        return summary
    }

    private static let summaryRequestID = "summary"

    /// Batch-translates every transcript line, and the summary, into the
    /// selected language and saves the result on the recording. Speaker
    /// names stay untranslated; only the spoken text goes through the
    /// session.
    private func translateTranscript(with session: TranslationSession) async {
        guard let target else { return }
        isTranslating = true
        defer { isTranslating = false }
        do {
            var requests = recording.transcript.enumerated().map { index, line in
                TranslationSession.Request(
                    sourceText: line.text, clientIdentifier: String(index))
            }
            // A summary still being written would be saved translated as the
            // placeholder, so it waits for a later visit.
            let translatesSummary = recording.summary != Recording.summaryPlaceholder
            if translatesSummary {
                requests.append(
                    TranslationSession.Request(
                        sourceText: recording.summary, clientIdentifier: Self.summaryRequestID))
            }
            // Falls back to the original text for any line the session skips,
            // keeping the saved lines positionally aligned with the transcript.
            var texts = recording.transcript.map(\.text)
            var summary: String?
            for response in try await session.translations(from: requests) {
                guard let id = response.clientIdentifier else { continue }
                if id == Self.summaryRequestID {
                    summary = response.targetText
                } else if let index = Int(id), texts.indices.contains(index) {
                    texts[index] = response.targetText
                }
            }
            recording.savedTranslations = (recording.savedTranslations ?? [:])
                .merging([target.code: texts]) { $1 }
            if let summary {
                recording.savedSummaryTranslations = (recording.savedSummaryTranslations ?? [:])
                    .merging([target.code: summary]) { $1 }
            }
            store.update(recording)
        } catch {
            translationError = error.localizedDescription
            self.target = nil
        }
    }
}

/// Renames the speakers of a single recording.
///
/// The diarizer labels voices "Speaker 1", "Speaker 2"… in the order it first
/// hears them; this lets the user swap those labels for real names, which then
/// apply to every line that speaker has in the transcript.
private struct SpeakerRenameSheet: View {
    let speakers: [String]
    /// Old name → new name, for every speaker shown.
    let onSave: ([String: String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var names: [String: String]

    init(speakers: [String], onSave: @escaping ([String: String]) -> Void) {
        self.speakers = speakers
        self.onSave = onSave
        _names = State(initialValue: Dictionary(uniqueKeysWithValues: speakers.map { ($0, $0) }))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(speakers, id: \.self) { speaker in
                        TextField(
                            speaker,
                            text: Binding(
                                get: { names[speaker] ?? speaker },
                                set: { names[speaker] = $0 }
                            )
                        )
                        .autocorrectionDisabled()
                        .foregroundStyle(EchoPalette.textPrimary)
                    }
                } footer: {
                    Text("Renaming a speaker updates every line they appear in. Leave a name blank to keep it as it is.")
                }
                // Same fill as RecordingCard and the Settings rows, so the
                // sheet reads as part of the app rather than a system form.
                .listRowBackground(EchoPalette.fillSecondary)
            }
            .scrollContentBackground(.hidden)
            .background(EchoPalette.surface)
            .navigationTitle("Rename Speakers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(names)
                        dismiss()
                    }
                }
            }
        }
        // Tints Cancel/Save and the text cursor; presentationBackground
        // carries the surface color behind the nav bar too, which
        // .background alone leaves grey.
        .tint(EchoPalette.primary)
        .presentationBackground(EchoPalette.surface)
    }
}

#Preview {
    NavigationStack {
        IndividualRecordingScreen(recording: Recording.samples[0])
    }
}
