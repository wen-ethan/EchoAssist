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
                .activitySystemActionForegroundColor(theme(context).primary)
        } dynamicIsland: { context in
            let accent = theme(context).primary
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text(isPaused(context) ? "Paused" : "Captioning")
                    } icon: {
                        StatusIcon(isPaused: isPaused(context), accent: accent)
                    }
                    .font(.headline)
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ElapsedTime(state: context.state)
                        .font(.headline)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        if let caption = context.state.latestCaption {
                            Text(caption)
                                .font(.callout)
                                .lineLimit(3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        StopButton()
                    }
                    .padding(.horizontal, 4)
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
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                StatusIcon(isPaused: isPaused, accent: theme.primary)
                    .font(.title)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isPaused ? "Captions paused" : "Live captions on")
                        .font(.headline)
                    ElapsedTime(state: context.state)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                StopButton()
            }
            if let caption = context.state.latestCaption {
                Text(caption)
                    .font(.callout)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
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

    var body: some View {
        Group {
            if let elapsed = state.pausedElapsed {
                Text(Duration.seconds(elapsed).formatted(.time(pattern: .minuteSecond)))
            } else {
                Text(state.timerStart, style: .timer)
            }
        }
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
    }
}

private struct StopButton: View {
    var body: some View {
        Button(intent: StopCaptioningIntent()) {
            Label("Stop", systemImage: "stop.fill")
                .font(.subheadline.weight(.semibold))
        }
        .tint(.red)
        .accessibilityLabel("Stop captioning and save")
    }
}
