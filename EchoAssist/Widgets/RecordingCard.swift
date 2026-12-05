//
//  RecordingCard.swift
//  EchoAssist
//
//  A reusable card representing a single saved recording's transcript.
//

import SwiftUI

/// A rounded card showing a recording's title and AI-generated summary.
/// Call this once per saved recording a user has.
struct RecordingCard: View {
    let recording: Recording
    /// Whether this is the recording open beside the list. Tinted with the
    /// same accent wash that marks the open page in the Settings sidebar.
    var isSelected = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(recording.title)
                        .font(.system(.title3, weight: .bold))
                        .foregroundStyle(EchoPalette.textPrimary)
                    if recording.isImported {
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(.subheadline, weight: .semibold))
                            .foregroundStyle(EchoPalette.primary)
                            .accessibilityLabel("Imported")
                    }
                }

                Text(recording.summary)
                    .font(EchoFont.reading(.subheadline))
                    .foregroundStyle(EchoPalette.textPrimary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Drawn here rather than left to the List's own disclosure
            // indicator, which sits outside the card's rounded rect.
            Image(systemName: "chevron.right")
                .font(.system(.footnote, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 86, alignment: .leading)
        .padding(.horizontal, 17)
        .padding(.vertical, 14)
        .background(
            isSelected ? EchoPalette.accentContainer : EchoPalette.fillSecondary,
            in: EchoCard.shape
        )
    }
}

#Preview {
    ZStack {
        EchoPalette.surface.ignoresSafeArea()
        VStack(spacing: 15) {
            ForEach(Recording.samples) { recording in
                RecordingCard(recording: recording)
            }
        }
        .padding(24)
    }
}
