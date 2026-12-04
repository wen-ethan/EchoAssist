//
//  WatchContentView.swift
//  EchoAssistWatch
//
//  One screen: a Start button when idle, and live captions with the elapsed
//  time and Stop (plus Resume, when paused) while recording.
//

import SwiftUI

struct WatchContentView: View {
    @Environment(WatchConnector.self) private var connector

    /// EchoAssist's purple, the default theme's accent.
    static let accent = Color(red: 0x7A / 255, green: 0x5F / 255, blue: 0xBF / 255)

    var body: some View {
        NavigationStack {
            Group {
                if let snapshot = connector.snapshot,
                    snapshot.state == .listening || snapshot.state == .paused
                {
                    CaptionsView(snapshot: snapshot)
                } else if connector.snapshot?.state == .preparing {
                    ProgressView("Preparing…")
                } else {
                    IdleView()
                }
            }
            .navigationTitle("EchoAssist")
        }
        .tint(Self.accent)
        .alert(
            "Couldn't Do That",
            isPresented: Binding(
                get: { connector.errorMessage != nil },
                set: { if !$0 { connector.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(connector.errorMessage ?? "")
        }
    }
}

private struct IdleView: View {
    @Environment(WatchConnector.self) private var connector

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Button {
                    connector.send(.start)
                } label: {
                    VStack(spacing: 6) {
                        if connector.pendingCommand == .start {
                            ProgressView()
                        } else {
                            Image(systemName: "mic.fill")
                                .font(.title)
                        }
                        Text("Start Captions")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .disabled(connector.pendingCommand != nil)

                if let language = connector.snapshot?.languageName, !language.isEmpty {
                    Text("Captions in \(language)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if !connector.isReachable {
                    Text("Keep your iPhone nearby. Captions come from EchoAssist on your iPhone.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 4)
        }
    }
}

private struct CaptionsView: View {
    let snapshot: WatchSnapshot
    @Environment(WatchConnector.self) private var connector

    private var isPaused: Bool { snapshot.state == .paused }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    header

                    if snapshot.lines.isEmpty {
                        Text(isPaused ? snapshot.status : "Listening…")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }

                    ForEach(snapshot.lines) { line in
                        CaptionLine(line: line)
                            .id(line.id)
                    }

                    controls
                        .id("controls")
                }
            }
            .onChange(of: snapshot.lines) {
                // Newest caption in view, the way the phone screen grows.
                if let last = snapshot.lines.last {
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
    }

    private var header: some View {
        HStack {
            Image(systemName: isPaused ? "pause.circle.fill" : "waveform.circle.fill")
                .foregroundStyle(isPaused ? Color.secondary : WatchContentView.accent)
                .symbolEffect(.pulse, isActive: !isPaused)
            Group {
                if let elapsed = snapshot.pausedElapsed {
                    Text(Duration.seconds(elapsed).formatted(.time(pattern: .minuteSecond)))
                } else if let start = snapshot.timerStart {
                    Text(start, style: .timer)
                }
            }
            .font(.headline.monospacedDigit())
            Spacer()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isPaused ? "Paused" : "Captioning")
    }

    private var controls: some View {
        VStack(spacing: 8) {
            if isPaused {
                Button {
                    connector.send(.resume)
                } label: {
                    Label("Resume", systemImage: "mic.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            Button(role: .destructive) {
                connector.send(.stop)
            } label: {
                if connector.pendingCommand == .stop {
                    ProgressView()
                } else {
                    Label("Stop & Save", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            .tint(.red)
        }
        .disabled(connector.pendingCommand != nil)
        .padding(.top, 6)
    }
}

/// One caption block, large, with the speaker in their own color.
private struct CaptionLine: View {
    let line: WatchSnapshot.Line

    /// Distinct, readable on black, and not the red of the Stop button.
    private static let speakerColors: [Color] = [
        WatchContentView.accent, .teal, .orange, .pink, .green, .yellow,
    ]

    private var speakerColor: Color {
        // "Speaker 3" → the third color, so colors follow the phone's
        // numbering. Anything else gets a color from its letters, which
        // stays the same every time (unlike `hashValue`).
        let number = line.speaker.split(separator: " ").last.flatMap { Int($0) }
        let index = number.map { max($0 - 1, 0) }
            ?? line.speaker.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return Self.speakerColors[index % Self.speakerColors.count]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(line.speaker)
                .font(.caption.weight(.semibold))
                .foregroundStyle(speakerColor)
            Text(line.text)
                .font(.title3)
                .foregroundStyle(line.isOpen ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
