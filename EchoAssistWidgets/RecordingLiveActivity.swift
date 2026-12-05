//
//  RecordingLiveActivity.swift
//  EchoAssistWidgets
//
//  The Live Activity shown while EchoAssist is captioning: elapsed listening
//  time, the latest caption, and a Stop button, on the Lock Screen and in the
//  Dynamic Island. Drawn in the theme the recording started with.
//

import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct RecordingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecordingActivityAttributes.self) { context in
            LockScreenView(context: context)
                // A see-through tint: iOS blurs the wallpaper behind it, so
                // the activity reads as glass instead of an opaque black slab.
                .activityBackgroundTint(Color.black.opacity(0.25))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let accent = theme(context).primary
            return DynamicIsland {
                // Icon and timer in the corners, the title on one line in
                // the middle, and the latest words with Stop beneath — the
                // corner regions are too narrow for a label.
                DynamicIslandExpandedRegion(.leading) {
                    StatusIcon(isPaused: isPaused(context), accent: accent)
                        .font(.system(size: 30))
                        .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ElapsedTime(state: context.state)
                        .font(.title3.weight(.semibold))
                        .padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(isPaused(context) ? "Captions paused" : "Live captions")
                        .font(.headline)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(alignment: .center, spacing: 12) {
                        Text(context.state.latestCaption ?? (isPaused(context) ? "Paused" : "Listening…"))
                            .font(.callout)
                            .foregroundStyle(
                                context.state.latestCaption == nil ? .secondary : .primary)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        StopButton()
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 4)
                }
            } compactLeading: {
                StatusIcon(isPaused: isPaused(context), accent: accent)
            } compactTrailing: {
                ElapsedTime(state: context.state)
                    .frame(maxWidth: 52)
                    .font(.caption.weight(.semibold))
            } minimal: {
                StatusIcon(isPaused: isPaused(context), accent: accent)
            }
            .keylineTint(accent)
        }
    }

    private func theme(_ context: ActivityViewContext<RecordingActivityAttributes>) -> EchoTheme {
        EchoTheme(rawValue: context.attributes.themeName) ?? .purple
    }

    private func isPaused(_ context: ActivityViewContext<RecordingActivityAttributes>) -> Bool {
        context.state.pausedElapsed != nil
    }
}

private struct LockScreenView: View {
    let context: ActivityViewContext<RecordingActivityAttributes>

    private var theme: EchoTheme {
        EchoTheme(rawValue: context.attributes.themeName) ?? .purple
    }

    private var isPaused: Bool { context.state.pausedElapsed != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                StatusIcon(isPaused: isPaused, accent: theme.primary)
                    .font(.system(size: 36))
                VStack(alignment: .leading, spacing: 1) {
                    Text(isPaused ? "Captions paused" : "Live captions")
                        .font(.headline)
                    ElapsedTime(state: context.state, alignment: .leading)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.75))
                }
                Spacer(minLength: 8)
                StopButton()
            }
            if let caption = context.state.latestCaption {
                Text(caption)
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
    }
}

private struct StatusIcon: View {
    let isPaused: Bool
    let accent: Color

    var body: some View {
        Image(systemName: isPaused ? "pause.circle.fill" : "waveform.circle.fill")
            .foregroundStyle(isPaused ? .secondary : accent)
            .accessibilityLabel(isPaused ? "Paused" : "Captioning")
    }
}

/// Counts up on its own while listening; frozen while paused.
private struct ElapsedTime: View {
    let state: RecordingActivityAttributes.ContentState
    /// A timer Text takes all the width it's offered, so its alignment
    /// decides where the digits sit: under the title on the Lock Screen,
    /// against the edge in the Dynamic Island.
    var alignment: TextAlignment = .trailing

    var body: some View {
        Group {
            if let elapsed = state.pausedElapsed {
                Text(Duration.seconds(elapsed).formatted(.time(pattern: .minuteSecond)))
            } else {
                Text(state.timerStart, style: .timer)
            }
        }
        .monospacedDigit()
        .multilineTextAlignment(alignment)
    }
}

private struct StopButton: View {
    var body: some View {
        // Drawn by hand: Live Activities don't render the glass button
        // styles (the button disappears), and a plain filled capsule shows
        // up the same on the Lock Screen and in the Dynamic Island.
        Button(intent: StopCaptioningIntent()) {
            Label("Stop", systemImage: "stop.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.85), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Stop captioning and save")
    }
}
