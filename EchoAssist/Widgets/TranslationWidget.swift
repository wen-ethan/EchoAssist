//
//  TranslationWidget.swift
//  EchoAssist
//
//  Liquid Glass translate button that toggles a language dropdown.
//

import SwiftUI

/// A Liquid Glass "translate" button. Tapping it shows the native Liquid
/// Glass dropdown for picking a language. The first choice is always the
/// original — "None (Spanish)" for a Spanish transcript — and the rest are
/// the enabled languages it can be translated into, never its own.
///
/// When a translation is selected, the label shows its name with the accent
/// highlight; on the original, it greys out to just the translate icon.
struct TranslationWidget: View {
    /// The translation shown, or nil for the original.
    @Binding var target: AppLanguage?
    /// The language the transcript is in.
    let source: AppLanguage
    /// What it can be translated into.
    let targets: [AppLanguage]
    /// Swaps the translate icon for a spinner and locks the menu while a
    /// translation is in flight, so a second language can't be queued.
    var isTranslating: Bool = false
    /// For live captions: how translations are laid out, offered in the
    /// menu while a translation is on.
    var display: Binding<LiveTranslationDisplay>? = nil
    var style: Style = .glass

    enum Style {
        /// A Liquid Glass button, floating over a transcript.
        case glass
        /// A small capsule matching the captions-language chip, for a row
        /// of controls.
        case chip
    }

    var body: some View {
        if style == .chip {
            menu
                .accessibilityValue(target?.name ?? "Original, \(source.name)")
        } else if let target {
            menu
                .menuStyle(.button)
                .buttonStyle(.glassProminent)
                .tint(EchoPalette.primaryFill)
                .accessibilityValue(target.name)
        } else {
            menu
                .menuStyle(.button)
                .buttonStyle(.glass)
                .tint(.secondary)
                .accessibilityValue("Original, \(source.name)")
        }
    }

    private var menu: some View {
        Menu {
            Picker("Language", selection: $target) {
                Text("None (\(source.name))").tag(AppLanguage?.none)
                ForEach(targets) { option in
                    Text(option.name).tag(AppLanguage?.some(option))
                }
            }
            if targets.isEmpty {
                Text("Turn on and download languages in Settings → Languages.")
            }
            if let display, target != nil {
                Picker("Show", selection: display) {
                    ForEach(LiveTranslationDisplay.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
                .pickerStyle(.inline)
            }
        } label: {
            if style == .chip {
                chipLabel
            } else if let target {
                HStack(spacing: 8) {
                    if isTranslating {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "translate")
                    }
                    Text(target.name)
                }
                .font(.system(.body, weight: .semibold))
                .padding(.horizontal, 16)
                .frame(height: 50)
            } else {
                if isTranslating {
                    ProgressView()
                        .frame(width: 50, height: 50)
                } else {
                    Image(systemName: "translate")
                        .font(.system(.title3, weight: .semibold))
                        .frame(width: 50, height: 50)
                }
            }
        }
        .accessibilityLabel(style == .chip ? "Live translation" : "Translate")
        // Blocks taps instead of using .disabled, which would grey the
        // glassProminent style out; the button stays tinted while loading.
        .allowsHitTesting(!isTranslating)
    }

    /// Accent-filled while translating, quiet while off. Off, it takes the
    /// page color, since it sits on a card.
    private var chipLabel: some View {
        HStack(spacing: 4) {
            if isTranslating {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: "translate")
            }
            if let target {
                Text(target.name)
            }
        }
        .font(.system(.subheadline, weight: .semibold))
        .foregroundStyle(target == nil ? Color.secondary : EchoPalette.primary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(target == nil ? EchoPalette.surface : EchoPalette.accentContainer, in: Capsule())
    }
}

#Preview {
    struct PreviewHost: View {
        @State private var target: AppLanguage?
        var body: some View {
            ZStack {
                EchoPalette.surface.ignoresSafeArea()
                TranslationWidget(
                    target: $target,
                    source: .english,
                    targets: Array(AppLanguage.catalog.dropFirst().prefix(4))
                )
            }
        }
    }
    return PreviewHost()
}
