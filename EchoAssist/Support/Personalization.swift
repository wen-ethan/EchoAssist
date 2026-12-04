//
//  Personalization.swift
//  EchoAssist
//
//  The look someone picks in Settings → Theme & Font: a color theme for the
//  whole app, and a reading font for the text they actually read — live
//  captions, transcripts and summaries. Menus, buttons and Settings keep the
//  system font so they stay consistent with iOS.
//

import CoreText
import Observation
import SwiftUI

@MainActor
@Observable
final class Personalization {
    static let shared = Personalization()

    var theme: EchoTheme {
        didSet { defaults.set(theme.rawValue, forKey: Keys.theme) }
    }

    var readingFont: ReadingFont {
        didSet { defaults.set(readingFont.rawValue, forKey: Keys.readingFont) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let theme = "colorTheme"
        static let readingFont = "readingFont"
    }

    private init() {
        theme = defaults.string(forKey: Keys.theme).flatMap(EchoTheme.init(rawValue:)) ?? .purple
        readingFont =
            defaults.string(forKey: Keys.readingFont).flatMap(ReadingFont.init(rawValue:)) ?? .system
    }
}

/// The font used for captions, transcripts and summaries.
enum ReadingFont: String, CaseIterable, Identifiable {
    case system
    case rounded
    case serif
    case monospaced
    /// Designed by the Braille Institute for low-vision readers: letters that
    /// are easy to confuse (I l 1, O 0, b d p q) are drawn to differ.
    case atkinsonHyperlegible

    var id: Self { self }

    var displayName: String {
        switch self {
        case .system: return "Default"
        case .rounded: return "Rounded"
        case .serif: return "Serif"
        case .monospaced: return "Monospaced"
        case .atkinsonHyperlegible: return "Atkinson Hyperlegible"
        }
    }

    var detail: String? {
        switch self {
        case .atkinsonHyperlegible: return "Designed for low-vision readers"
        default: return nil
        }
    }

    /// The font at a text style's size. Every case scales with Dynamic Type —
    /// the bundled font through `relativeTo:` — so the text-size settings
    /// keep working whichever is picked.
    func font(_ style: Font.TextStyle) -> Font {
        switch self {
        case .system: return .system(style)
        case .rounded: return .system(style, design: .rounded)
        case .serif: return .system(style, design: .serif)
        case .monospaced: return .system(style, design: .monospaced)
        case .atkinsonHyperlegible:
            BundledFonts.registerIfNeeded()
            return .custom(
                "AtkinsonHyperlegible-Regular",
                size: Self.defaultPointSize(for: style),
                relativeTo: style)
        }
    }

    /// Point sizes of the text styles at the default ("Large") text size —
    /// the size a custom font starts from before Dynamic Type scales it.
    private static func defaultPointSize(for style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: return 34
        case .title: return 28
        case .title2: return 22
        case .title3: return 20
        case .headline, .body: return 17
        case .callout: return 16
        case .subheadline: return 15
        case .footnote: return 13
        case .caption: return 12
        case .caption2: return 11
        @unknown default: return 17
        }
    }
}

/// Shorthand for the reading font, so call sites read `EchoFont.reading(.body)`.
enum EchoFont {
    static func reading(_ style: Font.TextStyle) -> Font {
        Personalization.shared.readingFont.font(style)
    }
}

/// Registers the fonts shipped in the app bundle, once. Done at runtime
/// rather than through `UIAppFonts`, which the generated Info.plist can't
/// express.
enum BundledFonts {
    private static var registered = false

    static func registerIfNeeded() {
        guard !registered else { return }
        registered = true
        let names = [
            "AtkinsonHyperlegible-Regular", "AtkinsonHyperlegible-Bold",
            "AtkinsonHyperlegible-Italic", "AtkinsonHyperlegible-BoldItalic",
        ]
        for name in names {
            guard let url = Bundle.main.url(forResource: name, withExtension: "ttf") else { continue }
            // Synchronous, so the font exists before the first view asks for it.
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}
