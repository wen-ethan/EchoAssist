//
//  ContentView.swift
//  EchoAssist
//
//  App root: hosts the native tab bar matching the Figma design.
//

import SwiftUI

struct ContentView: View {
    @Environment(ImportCenter.self) private var imports
    @Environment(\.scenePhase) private var scenePhase

    private enum AppTab {
        case settings, recording, pastRecordings
    }

    @State private var selectedTab: AppTab = .recording
    @AppStorage("hasSeenOnboarding") private var hasSeenOnboarding = false
    @AppStorage(TextSizePreference.useSystemKey) private var useSystemTextSize = true
    @AppStorage(TextSizePreference.customIndexKey)
    private var customTextSizeIndex = TextSizePreference.defaultIndex
    @AppStorage(AppearancePreference.key) private var appearance = AppearancePreference.system
    @State private var showOnboarding = false

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Settings", systemImage: "line.3.horizontal", value: .settings) {
                SettingsScreen()
            }

            Tab("Recording", systemImage: "record.circle", value: .recording) {
                CurrentRecordingScreen()
            }

            Tab("Past Recordings", systemImage: "waveform", value: .pastRecordings) {
                PastRecordingScreen()
            }
        }
        .tint(EchoPalette.primary)
        // An audio or video file shared from another app's share sheet:
        // imported from Past Recordings, where imports live.
        .onOpenURL { url in
            imports.receiveShared(url)
            selectedTab = .pastRecordings
        }
        // Shared through the share extension, which can't open the app:
        // waiting in the App Group folder for the app to come back.
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active, imports.receiveFromShareExtension() {
                selectedTab = .pastRecordings
            }
        }
        .onAppear {
            if !hasSeenOnboarding {
                showOnboarding = true
            }
        }
        .sheet(isPresented: $showOnboarding) {
            hasSeenOnboarding = true
        } content: {
            OnboardingSheet()
        }
        // When the user opts out of system Dynamic Type in Settings, every
        // screen (sheets included) renders at the app-specific size instead.
        .transformEnvironment(\.dynamicTypeSize) { size in
            if !useSystemTextSize {
                size = TextSizePreference.size(at: customTextSizeIndex)
            }
        }
        // Applied at the root so it reaches the whole window — tab bar and
        // presented sheets included — rather than one screen at a time.
        // `.system` resolves to nil, which leaves iOS in charge.
        .preferredColorScheme(appearance.colorScheme)
        // UIKit chrome (alerts, the search bar's Cancel, text cursors) takes
        // its tint from the window, not from SwiftUI's `tint` above.
        .onChange(of: Personalization.shared.theme, initial: true) { _, theme in
            applyWindowTint(theme)
        }
    }

    private func applyWindowTint(_ theme: EchoTheme) {
        let color = theme.primaryUIColor
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                window.tintColor = color
            }
        }
    }
}

#Preview {
    let store = RecordingStore()
    let session = RecordingSession(store: store)
    ContentView()
        .environment(store)
        .environment(session)
        .environment(ImportCenter(store: store, session: session))
}
