//
//  CurrentRecordingScreen.swift
//  EchoAssist
//
//  The live speech-to-caption recording screen. It only shows and controls
//  the app-wide RecordingSession (Support/RecordingSession.swift), which owns
//  the microphone, the model pipeline and saving.
//

import SwiftUI

struct CurrentRecordingScreen: View {
    @Environment(RecordingSession.self) private var session
    @State private var showSavedAlert = false
    @State private var translationUnavailable: AppLanguage?
    @AppStorage(LiveTranslationDisplay.key) private var translationDisplay = LiveTranslationDisplay.both
    /// Status and controls in one row under the captions whenever the screen
    /// is landscape. See `onSplitLayoutChange`.
    @State private var usesSplitLayout = false
    private let downloads = ModelDownloadCenter.shared
    private let languages = LanguageCenter.shared

    /// Stacked like a phone, or — wide and landscape, where height is the
    /// scarce dimension — status and the button sharing a row beneath the
    /// captions.
    private var arrangement: RecordingScreenLayout.Arrangement {
        usesSplitLayout ? .row : .stacked
    }

    var body: some View {
        NavigationStack {
            ZStack {
                EchoPalette.surface
                    .ignoresSafeArea()

                // One layout for every shape, so the same three views move
                // between arrangements instead of being swapped out; an
                // unfold or rotation then glides into place like the split
                // views on the other tabs rather than cutting.
                RecordingScreenLayout(arrangement: arrangement, spacing: 18) {
                    header
                    captionDisplay
                    controls
                }
                .padding()
                .animation(.smooth, value: arrangement)
            }
            // Any landscape screen, not only wide ones: the row fits at any
            // width, and an iPhone on its side is where height runs out.
            .onSplitLayoutChange($usesSplitLayout, requiresRegularWidth: false)
            .navigationTitle("EchoAssist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 8) {
                        Image("AppIconSmall")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 24, height: 24)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        Text("EchoAssist")
                            .font(.headline)
                    }
                }
            }
            // The session saves by itself when a recording stops, however
            // it was stopped; this only confirms it.
            .onChange(of: session.saveCount) {
                showSavedAlert = true
            }
            .alert("Transcript Saved", isPresented: $showSavedAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Your transcript was added to Past Recordings.")
            }
            .sheet(isPresented: firstRunExplainerShown) {
                InitialModelDownloadSheet()
            }
        }
    }

    private var firstRunExplainerShown: Binding<Bool> {
        Binding(
            get: { downloads.showFirstRunExplainer },
            set: { downloads.showFirstRunExplainer = $0 }
        )
    }

    /// One slim line above the captions: what's happening (with the elapsed
    /// time while recording) on the left, and the two choices that shape the
    /// captions — their language and a live translation — on the right, in a
    /// card, the same as the captions below.
    private var header: some View {
        // Always one row: the chips keep their size and the status text
        // gives way (shrinking a little, then truncating) when space runs
        // out on a narrow phone or at large text sizes.
        HStack(spacing: 10) {
            statusLine
            Spacer(minLength: 8)
            captionOptions
                .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(EchoPalette.fillSecondary, in: EchoCard.shape)
    }

    private var statusLine: some View {
        HStack(spacing: 10) {
            Image(systemName: headerIcon)
                .font(.title2)
                .foregroundStyle(isCaptioning ? EchoPalette.primary : .secondary)
                .symbolEffect(.pulse, isActive: isCaptioning)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                if session.isListening {
                    elapsedTime
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(EchoPalette.textPrimary)
                }
                // The full status when it fits, a one-word version when
                // the chips leave less room, and nothing — just the icon —
                // rather than a cut-off "Ready to…".
                ViewThatFits(in: .horizontal) {
                    Text(headerStatus)
                    if let short = shortStatus, short != headerStatus {
                        Text(short)
                    }
                    Color.clear.frame(width: 0, height: 0)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(headerStatus)
        }
    }

    private var captionOptions: some View {
        HStack(spacing: 8) {
            languageChip
            liveTranslateButton
        }
        .fixedSize()
    }

    /// Counts up while captioning; frozen while paused.
    @ViewBuilder
    private var elapsedTime: some View {
        if let elapsed = session.pausedElapsed {
            Text(Duration.seconds(elapsed).formatted(.time(pattern: .minuteSecond)))
        } else if let start = session.timerStart {
            Text(start, style: .timer)
        }
    }

    /// The language captions are in. Picked before a recording and locked
    /// during one; the choice is remembered for next time.
    private var languageChip: some View {
        let current = session.isListening ? session.language : languages.recordingLanguage
        return Menu {
            Picker("Captions Language", selection: Binding(
                get: { current.code },
                set: { languages.defaultLanguageCode = $0 }
            )) {
                ForEach(languages.captionLanguages) { language in
                    Text(language.name).tag(language.code)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Text(current.name)
                if !session.isListening {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(.caption2, weight: .semibold))
                }
            }
            .font(.system(.subheadline, weight: .semibold))
            .foregroundStyle(EchoPalette.primary)
        }
        .menuStyle(.button)
        .buttonStyle(.glass)
        .disabled(session.isListening || session.isPreparingModels)
        .accessibilityLabel("Captions language")
        .accessibilityValue(current.name)
        .task { await languages.refresh() }
    }

    /// Listening with the mic actually running — not paused.
    private var isCaptioning: Bool {
        session.isListening && !session.isPaused
    }

    private var headerIcon: String {
        if session.isPaused { return "pause.circle" }
        return session.isListening ? "waveform.circle.fill" : "waveform.circle"
    }

    /// The header line tracks the session while it is live or
    /// spinning up; outside of that, the download state takes priority so
    /// "Ready to caption" never shows before the models exist.
    private var headerStatus: String {
        if session.isListening || session.isPreparingModels {
            return session.statusMessage
        }
        if downloads.isDownloading {
            return "Downloading speech models…"
        }
        if !downloads.allDownloaded {
            return "Speech models needed"
        }
        return session.statusMessage
    }

    /// A short form of `headerStatus` for a narrow header.
    private var shortStatus: String? {
        let status = headerStatus
        let forms: [(match: String, short: String)] = [
            ("Ready", "Ready"),
            ("Paused", "Paused"),
            ("Preparing", "Preparing…"),
            ("Downloading", "Downloading…"),
            ("models needed", "Models needed"),
            ("Finishing", "Finishing…"),
            ("Saved", "Saved"),
            ("Microphone access", "Mic off"),
            ("microphone changed", "Paused"),
            ("Could", "Error"),
        ]
        return forms.first { status.localizedCaseInsensitiveContains($0.match) }?.short
    }

    private var hasAnyCaption: Bool {
        !session.lines.isEmpty || session.openBlock != nil || !session.pendingLine.isEmpty
    }

    private var captionDisplay: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !hasAnyCaption {
                    Text("Tap Start and captions appear here as people talk.")
                        .font(.system(.title2, design: .rounded, weight: .semibold))
                        .lineSpacing(4)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    closedLines

                    // The growing block: attributed text in black, with the
                    // not-yet-attributed tail appended in a lighter shade so
                    // new speech appears instantly and "solidifies" in place.
                    if let open = session.openBlock {
                        openBlockView(open)
                    } else if !session.pendingLine.isEmpty {
                        // Heard speech whose speaker isn't decided yet (the
                        // first second of a session).
                        Text(session.pendingLine)
                            .font(EchoFont.reading(.body))
                            .italic()
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(EchoPalette.fillSecondary, in: EchoCard.shape)
        .task(id: captionSource.code) {
            await languages.refreshPairs(from: captionSource.code)
        }
        .alert(
            "Translation Not Downloaded",
            isPresented: Binding(
                get: { translationUnavailable != nil },
                set: { if !$0 { translationUnavailable = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(
                "Download \(translationUnavailable?.name ?? "the language") in Settings → Languages "
                    + "to translate captions live."
            )
        }
    }

    // MARK: - Live translation

    private var translator: LiveTranslator { session.translator }

    /// The language captions are in now, or will be when Start is tapped.
    private var captionSource: AppLanguage {
        session.isListening ? session.language : languages.recordingLanguage
    }

    /// Live translation only offers pairs already downloaded, so turning it
    /// on never stops for a download prompt mid-conversation.
    private var liveTargets: [AppLanguage] {
        languages.enabledLanguages.filter {
            $0 != captionSource
                && languages.pairStatus(from: captionSource.code, to: $0.code) == .installed
        }
    }

    private var liveTranslateButton: some View {
        TranslationWidget(
            target: Binding(
                get: { translator.target },
                set: { target in
                    Task {
                        if await !session.setLiveTranslation(target), let target {
                            translationUnavailable = target
                        }
                    }
                }
            ),
            source: captionSource,
            targets: liveTargets,
            display: $translationDisplay
        )
    }

    /// Closed blocks, translated per the display setting. A block whose
    /// translation hasn't landed yet shows in the original meanwhile.
    @ViewBuilder
    private var closedLines: some View {
        if !translator.isActive {
            SpeakerTranscriptView(lines: session.lines)
        } else if translationDisplay == .translationOnly {
            SpeakerTranscriptView(
                lines: session.lines.map { line in
                    SpeakerLine(
                        id: line.id, speaker: line.speaker,
                        text: translator.translation(ofBlock: line.text) ?? line.text)
                })
        } else {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(Array(session.lines.enumerated()), id: \.element.id) { index, line in
                    VStack(alignment: .leading, spacing: 6) {
                        SpeakerTranscriptView(
                            lines: [line],
                            previousSpeaker: index > 0 ? session.lines[index - 1].speaker : nil)
                        if let translated = translator.translation(ofBlock: line.text) {
                            translationText(translated)
                        }
                    }
                }
            }
        }
    }

    private func openBlockView(_ open: SpeakerLine) -> some View {
        // Named only when someone new starts talking, like the closed lines.
        let speaker =
            session.lines.last?.speaker == open.speaker
            ? Text("")
            : Text("\(open.speaker): ").bold().foregroundStyle(EchoPalette.primary)
        let pending = session.pendingLine.isEmpty ? "" : " \(session.pendingLine)"
        let parts = translator.openBlockParts(open.text)
        return VStack(alignment: .leading, spacing: 6) {
            if translator.isActive && translationDisplay == .translationOnly {
                // Finished sentences in translation; the sentence still
                // being spoken stays in the original, lighter, until done.
                let done = Text(parts.translated).foregroundStyle(EchoPalette.textPrimary)
                let gap = parts.translated.isEmpty || parts.untranslated.isEmpty ? "" : " "
                let rest = Text("\(gap)\(parts.untranslated)\(pending)").foregroundStyle(.secondary)
                Text("\(speaker)\(done)\(rest)")
                    .font(EchoFont.reading(.body))
            } else {
                let spoken = Text(open.text).foregroundStyle(EchoPalette.textPrimary)
                let tail = Text(pending).foregroundStyle(.secondary)
                Text("\(speaker)\(spoken)\(tail)")
                    .font(EchoFont.reading(.body))
                if translator.isActive, !parts.translated.isEmpty {
                    translationText(parts.translated)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func translationText(_ text: String) -> some View {
        Text(text)
            .font(EchoFont.reading(.body))
            .foregroundStyle(EchoPalette.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("Translation: \(text)")
    }

    /// The one primary button, by state: Stop while listening (with Resume
    /// beside it while paused); a locked spinner while models download or
    /// compile; Download Models until the one-time download has happened;
    /// Start only once the models are ready.
    @ViewBuilder
    private var controls: some View {
        if session.isPaused {
            HStack(spacing: 12) {
                actionButton("Resume", icon: "mic.fill", tint: EchoPalette.primaryFill) {
                    session.resume()
                }
                actionButton("Stop", icon: "stop.fill", tint: .red) {
                    session.stopListening()
                }
            }
        } else if session.isListening {
            actionButton("Stop", icon: "stop.fill", tint: .red) {
                session.toggleListening()
            }
        } else if session.isPreparingModels {
            lockedButton("Preparing speech models…")
        } else if session.isImporting {
            lockedButton("Transcribing an imported file…")
        } else if downloads.isDownloading {
            lockedButton("Downloading models…")
        } else if !downloads.allDownloaded {
            actionButton(
                downloads.hasIncompleteDownload ? "Resume Download" : "Download Models",
                icon: downloads.hasIncompleteDownload
                    ? "arrow.clockwise.circle.fill" : "arrow.down.circle.fill",
                tint: EchoPalette.primaryFill
            ) {
                downloads.showFirstRunExplainer = true
            }
        } else {
            actionButton("Start", icon: "mic.fill", tint: EchoPalette.primaryFill) {
                session.toggleListening()
            }
        }
    }

    private func actionButton(
        _ title: String, icon: String, tint: Color, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .tint(tint)
    }

    private func lockedButton(_ title: String) -> some View {
        Button {
        } label: {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(title)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .tint(EchoPalette.primaryFill)
        .disabled(true)
    }
}

/// Places the recording screen's three subviews — status card, captions, and
/// controls, in that order — in either arrangement. A single `Layout` rather
/// than an `if` between stacks keeps each view's identity across a change,
/// so an animated arrangement change moves and resizes them in place.
struct RecordingScreenLayout: Layout {
    enum Arrangement: Equatable {
        /// Status on top, captions filling the middle, controls at the bottom.
        case stacked
        /// Captions filling the top; beneath them one row with the status on
        /// the leading side and the controls taking `controlsFraction` of
        /// the width on the trailing side.
        case row
    }

    /// The share of the row's width the controls get in `.row`.
    private let controlsFraction: CGFloat = 1 / 3

    var arrangement: Arrangement
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // Fills whatever it's offered, like the stacks it replaces.
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let (status, captions, controls) = (subviews[0], subviews[1], subviews[2])

        switch arrangement {
        case .stacked:
            let width = bounds.width
            let statusHeight = status.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            let controlsHeight = controls.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            let captionsHeight = max(0, bounds.height - statusHeight - controlsHeight - 2 * spacing)

            status.place(
                at: CGPoint(x: bounds.minX, y: bounds.minY),
                proposal: ProposedViewSize(width: width, height: statusHeight))
            captions.place(
                at: CGPoint(x: bounds.minX, y: bounds.minY + statusHeight + spacing),
                proposal: ProposedViewSize(width: width, height: captionsHeight))
            controls.place(
                at: CGPoint(x: bounds.minX, y: bounds.maxY),
                anchor: .bottomLeading,
                proposal: ProposedViewSize(width: width, height: controlsHeight))

        case .row:
            let rowWidth = bounds.width - spacing
            let controlsWidth = rowWidth * controlsFraction
            let statusWidth = rowWidth - controlsWidth
            let statusHeight = status.sizeThatFits(ProposedViewSize(width: statusWidth, height: nil)).height
            let controlsHeight = controls.sizeThatFits(ProposedViewSize(width: controlsWidth, height: nil)).height
            // The row is as tall as its taller member; both sit on its
            // midline.
            let rowHeight = max(statusHeight, controlsHeight)
            let rowMidY = bounds.maxY - rowHeight / 2

            captions.place(
                at: CGPoint(x: bounds.minX, y: bounds.minY),
                proposal: ProposedViewSize(
                    width: bounds.width, height: max(0, bounds.height - rowHeight - spacing)))
            status.place(
                at: CGPoint(x: bounds.minX, y: rowMidY),
                anchor: .leading,
                proposal: ProposedViewSize(width: statusWidth, height: statusHeight))
            controls.place(
                at: CGPoint(x: bounds.maxX, y: rowMidY),
                anchor: .trailing,
                proposal: ProposedViewSize(width: controlsWidth, height: controlsHeight))
        }
    }
}

#Preview {
    let store = RecordingStore()
    CurrentRecordingScreen()
        .environment(store)
        .environment(RecordingSession(store: store))
}
