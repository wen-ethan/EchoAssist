//
//  EchoAssistWidgetsBundle.swift
//  EchoAssistWidgets
//
//  Everything EchoAssist shows outside the app: the recording Live Activity
//  (Lock Screen and Dynamic Island) and the Start Captioning control for
//  Control Center, the Lock Screen and the Action button.
//

import SwiftUI
import WidgetKit

@main
struct EchoAssistWidgetsBundle: WidgetBundle {
    var body: some Widget {
        RecordingLiveActivity()
        StartCaptioningControl()
    }
}
