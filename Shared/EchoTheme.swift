//
//  EchoTheme.swift
//  EchoAssist
//
//  The color themes. Shared by the app and the widget extension, so the
//  Live Activity is drawn in the theme the recording started with. Each
//  target has its own copy of ThemeColors.xcassets (also in Shared), which
//  is why colors are looked up in `.main` — the bundle of whichever target
//  is running.
//

import SwiftUI

/// A color theme — the set of colors that change when someone picks a
/// different look in Settings → Theme & Font.
///
/// Adding another is two steps and no view changes: a case here, and a
/// folder of colorsets in the asset catalog, named after the case's
/// `displayName`, holding the same four colors. Every theme's white-on-fill,
/// accent-on-surface and accent-on-container pairs must meet WCAG AA (4.5:1)
/// in both light and dark.
///
/// What belongs in a theme is the accent and the tinted surface that goes
/// with it. Colors that carry meaning rather than brand — the neutral card
/// fill, body text, the yellow of a search hit — stay on `EchoPalette` and
/// are shared by every theme.
enum EchoTheme: String, CaseIterable, Identifiable {
    case purple
    case blue
    case green
    case orange
    case pink
    case graphite

    var id: Self { self }

    var displayName: String {
        switch self {
        case .purple: return "Purple"
        case .blue: return "Blue"
        case .green: return "Green"
        case .orange: return "Orange"
        case .pink: return "Pink"
        case .graphite: return "Graphite"
        }
    }

    /// The asset-catalog folder holding this theme's colorsets. The folder
    /// is marked as providing a namespace, so its colors are addressed
    /// "Purple/Primary" and two themes can both call a color "Primary".
    private var assetFolder: String { displayName }

    /// The accent as a UIKit color, light and dark variants intact, for
    /// chrome SwiftUI's `tint` doesn't reach (see `EchoPalette.theme`).
    var primaryUIColor: UIColor? {
        UIColor(named: "\(assetFolder)/Primary", in: .main, compatibleWith: nil)
    }

    /// The accent, for tints and for accent-colored text and icons. Purple
    /// (#6750A4) in light; a much lighter purple in dark, where the accent
    /// has to read as a *foreground* against the dark surface.
    var primary: Color { color("Primary") }

    /// The accent as a *filled* surface sitting behind a white label —
    /// prominent buttons. It can't just be `primary`: the light purple that
    /// makes accent text readable in dark mode is far too light to put white
    /// text on, so this stays dark in both schemes.
    var primaryFill: Color { color("PrimaryFill") }

    /// A soft wash of the accent, behind accent-colored content: the
    /// onboarding page dots and the privacy-policy callouts.
    var container: Color { color("Container") }

    /// The screen background — not neutral, but tinted towards the accent.
    /// Lavender-white in light, near-black plum in dark.
    var surface: Color { color("Surface") }

    private func color(_ name: String) -> Color {
        Color("\(assetFolder)/\(name)", bundle: .main)
    }
}
