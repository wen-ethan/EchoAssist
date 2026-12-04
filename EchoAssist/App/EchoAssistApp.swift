//
//  EchoAssistApp.swift
//  EchoAssist
//
//  Created by Ethan Wen on 7/7/26.
//

import SwiftUI

@main
struct EchoAssistApp: App {
    /// Owned here, above every window, so there is exactly one store and one
    /// recording session however many windows are open — two windows must
    /// never run two microphones or write the same file separately.
    @State private var store: RecordingStore
    @State private var session: RecordingSession
    @State private var imports: ImportCenter
    /// Keeps the Apple Watch in step with the session. Held only so it
    /// lives as long as the app; nothing reads it.
    @State private var watchBridge: WatchBridge

    init() {
        BundledFonts.registerIfNeeded()
        let store = RecordingStore()
        _store = State(initialValue: store)
        let session = RecordingSession(store: store)
        _session = State(initialValue: session)
        _imports = State(initialValue: ImportCenter(store: store, session: session))
        _watchBridge = State(initialValue: WatchBridge(session: session))

        // The Live Activity's Stop button and the Start Captioning control
        // run their intents in this process; these are what they call.
        RecordingIntentHandlers.start = { try await session.start() }
        RecordingIntentHandlers.stop = { await session.stop() }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .environment(session)
                .environment(imports)
        }
    }
}
