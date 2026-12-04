//
//  WatchConnector.swift
//  EchoAssistWatch
//
//  The Watch end of the iPhone connection: receives snapshots of the
//  captioning session, sends Start / Stop / Resume, and taps the wrist when
//  a different person starts talking.
//

import Foundation
import Observation
import WatchConnectivity
import WatchKit

@MainActor
@Observable
final class WatchConnector: NSObject {
    private(set) var snapshot: WatchSnapshot?
    /// Whether the iPhone can be reached right now.
    private(set) var isReachable = false
    /// A command in flight, so its button can show progress.
    private(set) var pendingCommand: WatchCommand?
    /// Why the last command failed, until it's dismissed.
    var errorMessage: String?

    private var lastSpeaker: String?

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ command: WatchCommand) {
        let wc = WCSession.default
        guard wc.isReachable else {
            errorMessage = "Your iPhone isn't reachable. Keep it nearby with EchoAssist installed."
            return
        }
        pendingCommand = command
        wc.sendMessage(
            [WatchMessageKey.command: command.rawValue],
            replyHandler: { reply in
                let error = reply[WatchMessageKey.error] as? String
                Task { @MainActor in
                    self.pendingCommand = nil
                    self.errorMessage = error
                }
            },
            errorHandler: { error in
                let message = error.localizedDescription
                Task { @MainActor in
                    self.pendingCommand = nil
                    self.errorMessage = message
                }
            }
        )
    }

    fileprivate func receive(_ data: Data) {
        guard let snapshot = try? JSONDecoder().decode(WatchSnapshot.self, from: data) else { return }
        tapIfSpeakerChanged(snapshot)
        self.snapshot = snapshot
    }

    fileprivate func setReachable(_ reachable: Bool) {
        isReachable = reachable
    }

    /// The same cue as on the phone: a tap when the captions switch to a
    /// different speaker, so turn-taking can be felt without looking.
    private func tapIfSpeakerChanged(_ snapshot: WatchSnapshot) {
        guard snapshot.state == .listening else {
            lastSpeaker = nil
            return
        }
        guard let speaker = snapshot.lines.last?.speaker else { return }
        if let lastSpeaker, lastSpeaker != speaker, snapshot.hapticsEnabled {
            WKInterfaceDevice.current().play(.directionUp)
        }
        lastSpeaker = speaker
    }
}

extension WatchConnector: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        let reachable = session.isReachable
        let context = session.receivedApplicationContext[WatchMessageKey.snapshot] as? Data
        Task { @MainActor in
            self.setReachable(reachable)
            if let context { self.receive(context) }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in self.setReachable(reachable) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let data = message[WatchMessageKey.snapshot] as? Data else { return }
        Task { @MainActor in self.receive(data) }
    }

    nonisolated func session(
        _ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]
    ) {
        guard let data = applicationContext[WatchMessageKey.snapshot] as? Data else { return }
        Task { @MainActor in self.receive(data) }
    }
}
