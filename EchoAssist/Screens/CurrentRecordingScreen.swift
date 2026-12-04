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

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: headerIcon)
                .font(.system(size: 42))
                .foregroundStyle(isCaptioning ? EchoPalette.primary : .secondary)
                .symbolEffect(.pulse, isActive: isCaptioning)

            VStack(alignment: .leading, spacing: 4) {
                Text(headerTitle)
                    .font(.headline)
                    .foregroundStyle(EchoPalette.textPrimary)
                Text(headerStatus)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer()

            languageChip
        }
        .padding(16)
        .background(EchoPalette.fillSecondary, in: EchoCard.shape)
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
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(EchoPalette.accentContainer, in: Capsule())
        }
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

    private var headerTitle: String {
        if session.isPaused { return "Live captions paused" }
        return session.isListening ? "Live captions on" : "Live captions off"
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
            return "One-time model download needed before captioning."
        }
        return session.statusMessage
    }

    private var hasAnyCaption: Bool {
        !session.lines.isEmpty || session.openBlock != nil || !session.pendingLine.isEmpty
    }

    private var captionDisplay: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !hasAnyCaption {
                    Text("Tap the microphone to start live captions.")
                        .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                        .lineSpacing(8)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    SpeakerTranscriptView(lines: session.lines)

                    // The growing block: attributed text in black, with the
                    // not-yet-attributed tail appended in a lighter shade so
                    // new speech appears instantly and "solidifies" in place.
                    if let open = session.openBlock {
                        let speaker = Text("\(open.speaker): ").bold().foregroundStyle(EchoPalette.textPrimary)
                        let spoken = Text(open.text).foregroundStyle(EchoPalette.textPrimary)
                        let pending = Text(session.pendingLine.isEmpty ? "" : " \(session.pendingLine)")
                            .foregroundStyle(.secondary)
                        Text("\(speaker)\(spoken)\(pending)")
                            .font(EchoFont.reading(.body))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if !session.pendingLine.isEmpty {
                        // Heard speech whose speaker isn't decided yet (the
                        // first second of a session).
                        Text(session.pendingLine)
                            .font(EchoFont.reading(.body))
                            .italic()
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Text("Updated \(session.lastUpdated, style: .time)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(EchoPalette.fillSecondary, in: EchoCard.shape)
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
