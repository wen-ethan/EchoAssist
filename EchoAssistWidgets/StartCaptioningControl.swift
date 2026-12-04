//
//  StartCaptioningControl.swift
//  EchoAssistWidgets
//
//  A control for Control Center, the Lock Screen and the Action button that
//  starts live captions without opening the app.
//

import AppIntents
import SwiftUI
import WidgetKit

struct StartCaptioningControl: ControlWidget {
    static let kind = "com.echoassist.start-captioning"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: StartCaptioningIntent()) {
                Label("Start Captioning", systemImage: "waveform.circle.fill")
            }
        }
        .displayName("Start Captioning")
        .description("Start live captions in EchoAssist.")
    }
}
