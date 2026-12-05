//
//  Theme.swift
//  EchoAssist
//
//  Shared design tokens pulled from the Figma variables.
//

import SwiftUI

/// Colors shared across the EchoAssist screens.
///
/// Every value lives in `Assets.xcassets` with a light and a dark variant, so
/// the whole app follows the color scheme without any `colorScheme` checks in
/// view code. Deciding what "dark" means for a color belongs in the catalog,
/// where Xcode can preview it; this enum only names the roles.
enum EchoPalette {
    /// The theme every screen draws from: the one picked in Settings.
    ///
    /// Read through `Personalization`, which is observable, so any view that
    /// uses a theme color in its body redraws when the theme changes — no
    /// view has to know a theme exists.
    ///
    /// One caveat. `ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME` points at
    /// `Purple/Primary`, which is what gives UIKit-backed chrome (alerts,
    /// confirmation dialogs, `searchable`'s Cancel, text cursors) its tint —
    /// that chrome never sees the SwiftUI `tint` set at the app root. So the
    /// app root also sets each window's `tintColor` when the theme changes.
    static var theme: EchoTheme { Personalization.shared.theme }

    // MARK: - From the theme

    static var surface: Color { theme.surface }
    static var primary: Color { theme.primary }
    static var primaryFill: Color { theme.primaryFill }
    static var accentContainer: Color { theme.container }

    // MARK: - Shared by every theme

    /// Fills/Secondary — card and search-field backgrounds (translucent gray,
    /// heavier in dark so cards stay visible against the darker surface).
    static let fillSecondary = Color("FillSecondary", bundle: .main)
    /// Body and title text. `Color.primary` already resolves to black on
    /// light and white on dark, so this is a name for the role rather than an
    /// asset — it exists so no screen reaches for a bare `.black` again.
    static let textPrimary = Color.primary
    /// Behind a transcript search hit. Translucent yellow over the light
    /// surface; opaque and much deeper in dark, where the same wash would
    /// leave white text sitting on a bright band.
    static let highlightMatch = Color("HighlightMatch", bundle: .main)
    /// Behind the *selected* search hit — the one the navigator scrolls to.
    static let highlightCurrentMatch = Color("HighlightCurrentMatch", bundle: .main)
}

/// The corner on a card laid out by hand — recording panels, past-recording
/// cards, the speech-model rows.
///
/// 20pt, the radius the recording screens were already drawing, now in one
/// place so a new card can't land on a different number. Continuous rather
/// than circular: the same radius drawn circular turns more abruptly at the
/// corner, and every card in the app curves the same way only if the style is
/// pinned here too.
///
/// The grouped lists in Settings are the one thing this doesn't cover. Those
/// cards are drawn by the system at its own (larger) radius, and there is no
/// API to ask it for a different one — so Settings and its subpages are a
/// little rounder than the cards here, deliberately.
enum EchoCard {
    static let cornerRadius: CGFloat = 20
    static let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
}

/// Whether the app follows the system appearance or pins itself to light or
/// dark. Set in Settings → Accessibility, applied once at the app root.
enum AppearancePreference: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    static let key = "appearancePreference"

    var id: Self { self }

    var label: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    /// What to hand `preferredColorScheme` — `nil` means "don't override".
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// Where the project lives. Shown as the contact point in the privacy policy
/// and as the source-code link in Settings.
enum EchoLinks {
    static let repositoryLabel = "github.com/wen-ethan/EchoAssist"
    static let repository = URL(string: "https://\(repositoryLabel)")!
    /// The privacy policy lives only on the website, so there's one copy to
    /// keep current. Published from docs/privacy.html.
    static let privacyPolicy = URL(string: "https://wen-ethan.github.io/EchoAssist/privacy.html")!
}

/// The app-specific text size override, shared between Settings (which sets
/// it) and the app root (which applies it to every screen).
enum TextSizePreference {
    static let useSystemKey = "useSystemTextSize"
    static let customIndexKey = "customTextSizeIndex"
    /// Index of `.large` in `DynamicTypeSize.allCases` — the system default.
    static let defaultIndex = 3
    static let maxIndex = DynamicTypeSize.allCases.count - 1

    static func size(at index: Int) -> DynamicTypeSize {
        DynamicTypeSize.allCases[min(max(index, 0), maxIndex)]
    }
}

/// A single line of transcript attributed to a speaker.
struct SpeakerLine: Identifiable, Hashable, Codable {
    var id = UUID()
    /// The diarizer names speakers "Speaker 1", "Speaker 2"…; the user can
    /// rename them afterwards from the recording's menu.
    var speaker: String
    let text: String
}

/// Renders a speaker-labeled transcript: the speaker's name in bold accent
/// color, then what they said. A new paragraph starts after each long pause,
/// but the name only shows when the speaker changes, so one person talking
/// in bursts reads as a run of paragraphs rather than "Speaker 1:" on
/// every line.
struct SpeakerTranscriptView: View {
    let lines: [SpeakerLine]
    /// Non-empty while the user searches the transcript: every occurrence in
    /// the spoken text is highlighted, and the one whose ordinal (counted
    /// across all lines) equals `currentMatch` gets the stronger color.
    var searchTerm = ""
    var currentMatch = 0
    /// Who spoke just before the first line, when this view continues a
    /// transcript drawn elsewhere, so a continuing speaker isn't renamed.
    var previousSpeaker: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows, id: \.line.id) { row in
                let body = highlighted(row.line.text, firstOrdinal: row.firstOrdinal)
                Group {
                    if row.showsSpeaker {
                        let speaker = Text("\(row.line.speaker): ").bold()
                            .foregroundStyle(EchoPalette.primary)
                        Text("\(speaker)\(body)")
                    } else {
                        Text(body)
                            .accessibilityLabel("\(row.line.speaker): \(row.line.text)")
                    }
                }
                .font(EchoFont.reading(.body))
                .foregroundStyle(EchoPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                // A change of speaker gets the full gap; the same speaker
                // carrying on after a pause, a paragraph's worth.
                .padding(.top, row.index == 0 ? 0 : (row.showsSpeaker ? 20 : 10))
                .id(row.line.id)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private struct Row {
        let index: Int
        let line: SpeakerLine
        let firstOrdinal: Int
        let showsSpeaker: Bool
    }

    private var rows: [Row] {
        let ordinals = firstOrdinals
        return lines.indices.map { index in
            let before = index == 0 ? previousSpeaker : lines[index - 1].speaker
            return Row(
                index: index, line: lines[index], firstOrdinal: ordinals[index],
                showsSpeaker: before != lines[index].speaker)
        }
    }

    /// Global ordinal of each line's first match, so per-line highlighting
    /// knows which of its occurrences is the current one.
    private var firstOrdinals: [Int] {
        var running = 0
        return lines.map { line in
            defer { running += line.text.matchRanges(of: searchTerm).count }
            return running
        }
    }

    private func highlighted(_ text: String, firstOrdinal: Int) -> AttributedString {
        var result = AttributedString()
        var cursor = text.startIndex
        for (offset, range) in text.matchRanges(of: searchTerm).enumerated() {
            result += AttributedString(text[cursor..<range.lowerBound])
            var match = AttributedString(text[range])
            match.backgroundColor = firstOrdinal + offset == currentMatch
                ? EchoPalette.highlightCurrentMatch
                : EchoPalette.highlightMatch
            result += match
            cursor = range.upperBound
        }
        result += AttributedString(text[cursor...])
        return result
    }
}

extension String {
    /// Every case- and diacritic-insensitive occurrence of `term`, in order.
    /// The search bar's match count and the transcript highlights both build
    /// on this, so they can never disagree.
    func matchRanges(of term: String) -> [Range<String.Index>] {
        guard !term.isEmpty else { return [] }
        var ranges: [Range<String.Index>] = []
        var searchStart = startIndex
        while let range = range(
            of: term,
            options: [.caseInsensitive, .diacriticInsensitive],
            range: searchStart..<endIndex
        ) {
            ranges.append(range)
            searchStart = range.upperBound
        }
        return ranges
    }
}
