//
//  TranslationWidget.swift
//  EchoAssist
//
//  Liquid Glass translate pill that opens a language dropdown.
//

import SwiftUI

/// A small Liquid Glass "translate" pill, sized to sit in a row of controls
/// next to the captions-language chip. Tapping it shows the native Liquid
/// Glass dropdown for picking a language. The first choice is always the
/// original — "None (Spanish)" for a Spanish transcript — and the rest are
/// the enabled languages it can be translated into, never its own.
///
/// When a translation is selected, the pill shows its name with the accent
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

    var body: some View {
        if let target {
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
            label
        }
        .accessibilityLabel(display == nil ? "Translate" : "Live translation")
        // Blocks taps instead of using .disabled, which would grey the
        // glassProminent style out; the pill stays tinted while loading.
        .allowsHitTesting(!isTranslating)
    }

    /// The glass button styles above supply the pill; this is only what's
    /// inside it.
    private var label: some View {
        HStack(spacing: 4) {
            if isTranslating {
                ProgressView()
                    .controlSize(.mini)
                    .tint(.white)
            } else {
                Image(systemName: "translate")
            }
            if let target {
                Text(target.name)
            }
        }
        .font(.system(.subheadline, weight: .semibold))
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
