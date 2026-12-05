//
//  ShareViewController.swift
//  EchoAssistShare
//
//  "Share → EchoAssist" from Voice Memos or any app with audio or video.
//  iOS doesn't let a share extension open its app, so this copies the file
//  into the App Group inbox (see SharedInbox) and says so; the app asks for
//  the language and imports it the next time it's opened.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        model.finish = { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
        let host = UIHostingController(rootView: ShareView(model: model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
        model.add(from: providers)
    }
}

@MainActor
@Observable
final class ShareModel {
    enum State {
        case adding
        case added(String)
        case failed(String)
    }

    var state = State.adding
    var finish: () -> Void = {}

    func add(from providers: [NSItemProvider]) {
        guard
            let provider = providers.first(where: { Self.mediaType(of: $0) != nil }),
            let type = Self.mediaType(of: provider)
        else {
            state = .failed("This item isn't audio or video.")
            return
        }
        let suggestedName = provider.suggestedName
        Task {
            do {
                let name = try await Self.copy(from: provider, type: type, suggestedName: suggestedName)
                state = .added((name as NSString).deletingPathExtension)
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    private static func mediaType(of provider: NSItemProvider) -> UTType? {
        provider.registeredContentTypes.first { $0.conforms(to: .audiovisualContent) }
    }

    /// The provider's file only exists until its handler returns, so it's
    /// copied into the inbox right there.
    private nonisolated static func copy(
        from provider: NSItemProvider, type: UTType, suggestedName: String?
    ) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(for: type) { url, _, error in
                guard let url else {
                    continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown))
                    return
                }
                let name = fileName(for: url, suggestedName: suggestedName)
                do {
                    try SharedInbox.add(url, named: name)
                    continuation.resume(returning: name)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// The name the recording is titled by: Voice Memos gives the memo's
    /// title as the suggested name, while the file itself has a temporary one.
    private nonisolated static func fileName(for url: URL, suggestedName: String?) -> String {
        guard let suggestedName, !suggestedName.isEmpty else { return url.lastPathComponent }
        let fileExtension = url.pathExtension
        guard (suggestedName as NSString).pathExtension.isEmpty, !fileExtension.isEmpty else {
            return suggestedName
        }
        return "\(suggestedName).\(fileExtension)"
    }
}

struct ShareView: View {
    let model: ShareModel

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(32)
                .navigationTitle("EchoAssist")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: model.finish)
                            .disabled(isAdding)
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .adding:
            ProgressView("Adding…")
        case .added(let title):
            ContentUnavailableView {
                Label("Added to EchoAssist", systemImage: "checkmark.circle.fill")
                    .symbolRenderingMode(.multicolor)
            } description: {
                Text("Open EchoAssist to transcribe “\(title)”.")
            }
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't Add This File", systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
            } description: {
                Text(message)
            }
        }
    }

    private var isAdding: Bool {
        if case .adding = model.state { return true }
        return false
    }
}
