//
//  WatchBridge.swift
//  EchoAssist
//
//  The iPhone end of the Watch connection. It watches RecordingSession and
//  sends the Watch a snapshot whenever something visible changes, and it
//  carries out the Watch's Start, Stop and Resume.
//
//  Starting from the Watch has one limit: iOS doesn't let an app turn the
//  microphone on from the background except through the Start Captioning
//  control (an AudioRecordingIntent). So if the iPhone app isn't open, a
//  Start from the Watch fails and the Watch says to open the app. Stop and
//  Resume of a recording already running work either way.
//

import Foundation
import Observation
import UIKit
import WatchConnectivity

@MainActor
final class WatchBridge: NSObject {
    private let session: RecordingSession
    private var lastSent: WatchSnapshot?
    private var lastSendTime = Date.distantPast
    private var pendingSend: Task<Void, Never>?

    /// Captions change several times a second; the Watch gets at most this
    /// many updates per second, which reads as live without flooding the
    /// connection or the Watch's battery.
    private static let minimumInterval: TimeInterval = 0.35
    /// How many caption blocks the Watch shows.
    private static let lineCount = 5
    /// Characters kept per block — enough for a Watch screen, and it keeps
    /// every message far below WatchConnectivity's size limit.
    private static let lineLength = 280

    init(session: RecordingSession) {
        self.session = session
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        observe()
    }

    // MARK: - Snapshots

    private func snapshot() -> WatchSnapshot {
        let state: WatchSnapshot.State
        if session.isPreparingModels {
            state = .preparing
        } else if session.isListening {
            state = session.isPaused ? .paused : .listening
        } else {
            state = .idle
        }

        var lines = session.lines.suffix(Self.lineCount).map {
            WatchSnapshot.Line(id: $0.id, speaker: $0.speaker, text: Self.tail($0.text), isOpen: false)
        }
        if let open = session.openBlock {
            let pending = session.pendingLine.isEmpty ? "" : " \(session.pendingLine)"
            lines.append(
                WatchSnapshot.Line(
                    id: open.id, speaker: open.speaker, text: Self.tail(open.text + pending), isOpen: true))
        }

        return WatchSnapshot(
            state: state,
            status: session.statusMessage,
            timerStart: session.timerStart,
            pausedElapsed: session.pausedElapsed,
            languageName: (session.isListening ? session.language : LanguageCenter.shared.recordingLanguage).name,
            lines: Array(lines.suffix(Self.lineCount)),
            hapticsEnabled: UserDefaults.standard.object(forKey: "hapticsEnabled") as? Bool ?? true
        )
    }

    /// Re-arms after every change: Observation reports one change per
    /// registration.
    private func observe() {
        withObservationTracking {
            _ = snapshot()
        } onChange: {
            // Strong: the bridge lives as long as the app does.
            Task { @MainActor in
                self.scheduleSend()
                self.observe()
            }
        }
    }

    private func scheduleSend() {
        guard pendingSend == nil else { return }
        let wait = max(0, Self.minimumInterval - Date.now.timeIntervalSince(lastSendTime))
        pendingSend = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            self?.pendingSend = nil
            self?.send()
        }
    }

    private func send(force: Bool = false) {
        let wc = WCSession.default
        guard wc.activationState == .activated, wc.isPaired, wc.isWatchAppInstalled else { return }
        let snapshot = snapshot()
        guard force || snapshot != lastSent,
            let data = try? JSONEncoder().encode(snapshot)
        else { return }
        let stateChanged = snapshot.state != lastSent?.state
        lastSent = snapshot
        lastSendTime = .now

        let message: [String: Any] = [WatchMessageKey.snapshot: data]
        if wc.isReachable {
            wc.sendMessage(message, replyHandler: nil, errorHandler: nil)
        }
        // The application context is what the Watch app finds when it next
        // opens. Only state changes go there; it doesn't need every word.
        if stateChanged || force {
            try? wc.updateApplicationContext(message)
        }
    }

    private static func tail(_ text: String) -> String {
        guard text.count > lineLength else { return text }
        return "…" + text.suffix(lineLength)
    }

    // MARK: - Commands

    /// Carries out a Watch command. Returns an error message, or nil.
    private func perform(_ command: WatchCommand?) async -> String? {
        switch command {
        case .start:
            do {
                try await session.start()
                return nil
            } catch {
                if UIApplication.shared.applicationState != .active {
                    return "Open EchoAssist on your iPhone to start captioning."
                }
                return error.localizedDescription
            }
        case .stop:
            await session.stop()
            return nil
        case .resume:
            session.resume()
            return session.isPaused ? session.statusMessage : nil
        case nil:
            return "Update EchoAssist on your iPhone."
        }
    }
}

extension WatchBridge: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        Task { @MainActor in self.send(force: true) }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// Happens when the person switches to another Watch; reconnect to it.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.send(force: true) }
    }

    nonisolated func session(
        _ session: WCSession, didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        let command = (message[WatchMessageKey.command] as? String).flatMap(WatchCommand.init(rawValue:))
        nonisolated(unsafe) let reply = replyHandler
        Task { @MainActor in
            if let error = await self.perform(command) {
                reply([WatchMessageKey.error: error])
            } else {
                reply([:])
            }
        }
    }
}
