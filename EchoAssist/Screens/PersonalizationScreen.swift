//
//  PersonalizationScreen.swift
//  EchoAssist
//
//  Settings subpage for the color theme and the reading font. Both apply the
//  moment they're picked, and the preview at the bottom shows the font on a
//  sample transcript.
//

import SwiftUI

struct PersonalizationScreen: View {
    @Bindable private var personalization = Personalization.shared

    var body: some View {
        List {
            themeSection
            fontSection
            previewSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(EchoPalette.surface.ignoresSafeArea())
        .navigationTitle("Theme & Font")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Theme

    private var themeSection: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 12)], spacing: 16) {
                ForEach(EchoTheme.allCases) { theme in
                    themeSwatch(theme)
                }
            }
            .padding(.vertical, 12)
        } header: {
            Text("Color Theme")
        }
        .listRowBackground(EchoPalette.fillSecondary)
    }

    private func themeSwatch(_ theme: EchoTheme) -> some View {
        let isSelected = personalization.theme == theme
        return Button {
            withAnimation(.smooth) {
                personalization.theme = theme
            }
        } label: {
            VStack(spacing: 8) {
                Circle()
                    .fill(theme.primaryFill)
                    .frame(width: 44, height: 44)
                    .overlay {
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(.body, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    // A ring in the theme's own accent marks the pick, so it
                    // doesn't rely on the checkmark alone.
                    .padding(4)
                    .overlay {
                        Circle()
                            .strokeBorder(isSelected ? theme.primary : .clear, lineWidth: 2.5)
                    }
                Text(theme.displayName)
                    .font(.caption)
                    .foregroundStyle(EchoPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(theme.displayName) theme")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Font

    private var fontSection: some View {
        Section {
            ForEach(ReadingFont.allCases) { font in
                Button {
                    personalization.readingFont = font
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(font.displayName)
                                .font(font.font(.body))
                                .foregroundStyle(EchoPalette.textPrimary)
                            if let detail = font.detail {
                                Text(detail)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if personalization.readingFont == font {
                            Image(systemName: "checkmark")
                                .font(.system(.body, weight: .semibold))
                                .foregroundStyle(EchoPalette.primary)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(personalization.readingFont == font ? .isSelected : [])
            }
        } header: {
            Text("Reading Font")
        } footer: {
            Text(
                "Used for live captions, transcripts and summaries. Menus and buttons "
                    + "keep the system font. Every option follows your text size."
            )
        }
        .listRowBackground(EchoPalette.fillSecondary)
    }

    // MARK: - Preview

    /// Picked to show off the letters a reading font has to tell apart:
    /// I, l and 1; O and 0.
    private static let sampleLines = [
        SpeakerLine(speaker: "Speaker 1", text: "Are we still meeting at 3:30 on Thursday?"),
        SpeakerLine(speaker: "Speaker 2", text: "Yes — Room 101. I'll bring the I/O slides."),
    ]

    private var previewSection: some View {
        Section {
            SpeakerTranscriptView(lines: Self.sampleLines)
                .padding(.vertical, 8)
        } header: {
            Text("Preview")
        }
        .listRowBackground(EchoPalette.fillSecondary)
    }
}

#Preview {
    NavigationStack {
        PersonalizationScreen()
    }
}
