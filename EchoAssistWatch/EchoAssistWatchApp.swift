//
//  EchoAssistWatchApp.swift
//  EchoAssistWatch
//
//  EchoAssist on Apple Watch: live captions on the wrist, Start and Stop,
//  and a tap when the speaker changes. The iPhone does all the listening
//  and transcribing; this app shows what it sends (see WatchConnector).
//

import SwiftUI

@main
struct EchoAssistWatchApp: App {
    @State private var connector = WatchConnector()

    var body: some Scene {
        WindowGroup {
            WatchContentView()
                .environment(connector)
        }
    }
}
