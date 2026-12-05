//
//  SharedInbox.swift
//  EchoAssist
//
//  Where the share extension leaves audio for the app. A share extension
//  can't open the app, so "Share → EchoAssist" (from Voice Memos and any
//  other app) copies the file into this App Group folder, and the app
//  picks it up the next time it comes to the front.
//
//  Each file sits in its own folder, so two recordings with the same name
//  don't collide and the file keeps the name its title comes from.
//

import Foundation

nonisolated enum SharedInbox {
    static let appGroup = "group.com.echoassist.iosdev"

    static var folder: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("Inbox", isDirectory: true)
    }

    /// Copies a shared file in, keeping its name. Called by the extension.
    static func add(_ source: URL, named name: String) throws {
        guard let folder else { throw CocoaError(.fileNoSuchFile) }
        let holder = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: holder, withIntermediateDirectories: true)
        let safeName = name.replacingOccurrences(of: "/", with: "-")
        try FileManager.default.copyItem(at: source, to: holder.appendingPathComponent(safeName))
    }

    /// Moves the oldest waiting file out of the shared folder into
    /// `destination`, returning where it landed. Called by the app.
    static func takeOldest(into destination: URL) -> URL? {
        guard let folder else { return nil }
        let fileManager = FileManager.default
        let holders =
            (try? fileManager.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.creationDateKey],
                options: .skipsHiddenFiles)) ?? []
        let sorted = holders.sorted { creationDate($0) < creationDate($1) }
        for holder in sorted {
            defer { try? fileManager.removeItem(at: holder) }
            guard
                let file = try? fileManager.contentsOfDirectory(
                    at: holder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
                ).first
            else { continue }
            do {
                try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
                let target = destination.appendingPathComponent(file.lastPathComponent)
                try? fileManager.removeItem(at: target)
                try fileManager.moveItem(at: file, to: target)
                return target
            } catch {
                continue
            }
        }
        return nil
    }

    private static func creationDate(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
    }
}
