//
//  LiveActivityController.swift
//  EchoAssist
//
//  Starts, updates and ends the recording Live Activity for RecordingSession,
//  and posts the one notification the app sends: when iOS stops captioning
//  while the app isn't on screen.
//

import ActivityKit
import Foundation
import UIKit
import UserNotifications

@MainActor
final class LiveActivityController {
    private typealias Attributes = RecordingActivityAttributes

    private var activity: Activity<Attributes>?
    private var state = Attributes.ContentState(timerStart: .now)
    private var lastCaptionPush = Date.distantPast
    private var trailingCaptionPush: Task<Void, Never>?

    /// Captions change several times a second; the activity gets at most one
    /// update per interval, which is plenty for a glance and easy on the
    /// system's update budget.
    private static let captionInterval: TimeInterval = 4
    /// Long enough for two lines on the Lock Screen.
    private static let captionLength = 140

    // MARK: - Lifecycle

    /// Shows the activity. Called when a recording starts, while the app is
    /// in front or inside `StartCaptioningIntent`, the two places iOS allows
    /// it.
    func start(at startedAt: Date, theme: EchoTheme) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        end()
        state = Attributes.ContentState(timerStart: startedAt)
        do {
            activity = try Activity.request(
                attributes: Attributes(themeName: theme.rawValue),
                content: ActivityContent(state: state, staleDate: nil)
            )
        } catch {
            print("LiveActivityController: couldn't start activity — \(error)")
        }
    }

    func paused(elapsed: TimeInterval) {
        state.pausedElapsed = elapsed
        push()
    }

    /// `timerStart` is the start moved later by all time spent paused.
    func resumed(timerStart: Date) {
        state.pausedElapsed = nil
        state.timerStart = timerStart
        push()
    }

    /// Takes the latest caption, sending it now if the last update was long
    /// enough ago, or once the interval is up otherwise — so the last thing
    /// said always shows up, even if speech stops right after it.
    func captionChanged(_ caption: String) {
        let trimmed = Self.tail(of: caption)
        guard trimmed != state.latestCaption, activity != nil else { return }
        state.latestCaption = trimmed

        let wait = Self.captionInterval - Date.now.timeIntervalSince(lastCaptionPush)
        guard wait > 0 else {
            lastCaptionPush = .now
            push()
            return
        }
        guard trailingCaptionPush == nil else { return }
        trailingCaptionPush = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled else { return }
            self.trailingCaptionPush = nil
            self.lastCaptionPush = .now
            self.push()
        }
    }

    func end() {
        trailingCaptionPush?.cancel()
        trailingCaptionPush = nil
        guard let activity else { return }
        self.activity = nil
        let final = ActivityContent(state: state, staleDate: nil)
        Task {
            await activity.end(final, dismissalPolicy: .immediate)
        }
    }

    /// Activities left over from a run that ended without cleaning up — the
    /// app was force-quit or crashed mid-recording. Nothing is recording at
    /// launch, so none of them are true any more.
    static func endLeftovers() {
        for activity in Activity<Attributes>.activities {
            Task {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    private func push() {
        guard let activity else { return }
        let content = ActivityContent(state: state, staleDate: nil)
        Task {
            await activity.update(content)
        }
    }

    /// The end of the caption, cut at a word boundary, so the Lock Screen
    /// shows what was said most recently.
    private static func tail(of caption: String) -> String {
        let text = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > captionLength else { return text }
        let cut = text.suffix(captionLength)
        let clean = cut.firstIndex(of: " ").map { cut[cut.index(after: $0)...] } ?? cut
        return "…" + clean
    }

    // MARK: - Notifications

    /// Asks for *provisional* permission: no prompt, and notifications are
    /// delivered quietly to Notification Center until the person decides to
    /// keep them. Called when a recording starts, so there's never a prompt
    /// on launch.
    static func requestQuietNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .provisional]) { _, _ in }
    }

    /// Tells the person captioning stopped and needs them — only when the
    /// app isn't on screen, where the recording screen already says so.
    static func notifyPausedInBackground() {
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = "Captioning paused"
        content.body = "Another app took the microphone. Open EchoAssist to resume or save."
        let request = UNNotificationRequest(
            identifier: "captioning-paused", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
