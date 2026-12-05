//
//  PastRecordingScreen.swift
//  EchoAssist
//
//  Implements the "Past Recording Screen" from Figma using native SwiftUI.
//

import SwiftUI
import UniformTypeIdentifiers

struct PastRecordingScreen: View {
    @Environment(RecordingStore.self) private var store
    @Environment(ImportCenter.self) private var imports
    @State private var isPickingFile = false
    /// A picked file waiting for its language to be chosen.
    @State private var fileAwaitingLanguage: URL?
    private let languages = LanguageCenter.shared

    @State private var searchTerm = ""
    /// Drives navigation instead of a NavigationLink: a link inside a List
    /// always draws its own disclosure chevron outside the card, and there is
    /// no API to suppress it. A plain Button draws nothing, so the card can
    /// own the arrow.
    ///
    /// Stored as an ID and looked up in the store, so the detail always shows
    /// the latest copy and clears itself when it's deleted.
    @State private var selectedRecordingID: Recording.ID?
    /// Whether the recording is pushed over the list when only one of them
    /// fits. Kept separate from the selection so the split view can still
    /// show the last recording after the user backs out of it.
    @State private var isShowingDetail = false
    /// List and recording side by side, rather than the recording pushed over
    /// the list. See `onSplitLayoutChange`.
    @State private var usesSplitLayout = false
    /// Targets of the row actions' rename alert and delete confirmation.
    @State private var renaming: Recording?
    @State private var draftTitle = ""
    @State private var pendingDelete: Recording?

    private var filteredRecordings: [Recording] {
        let query = searchTerm.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.recordings }
        return store.recordings.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || $0.summary.localizedCaseInsensitiveContains(query)
        }
    }

    private var selectedRecording: Recording? {
        selectedRecordingID.flatMap(store.recording(id:))
    }

    var body: some View {
        Group {
            if usesSplitLayout {
                NavigationSplitView(preferredCompactColumn: compactColumn) {
                    recordingsList
                } detail: {
                    if let selectedRecording {
                        detail(for: selectedRecording)
                    } else {
                        ContentUnavailableView(
                            "No Recording Selected",
                            systemImage: "waveform",
                            description: Text("Choose a recording to see its transcript.")
                        )
                        .background(EchoPalette.surface.ignoresSafeArea())
                    }
                }
            } else {
                NavigationStack {
                    recordingsList
                        .navigationDestination(isPresented: showsPushedDetail) {
                            if let selectedRecording {
                                detail(for: selectedRecording)
                            }
                        }
                }
            }
        }
        // Side by side on iPad, the split view starts below the floating tab
        // bar rather than running under it, leaving the window's default
        // background showing above it. Fill that strip with the surface too.
        .background(EchoPalette.surface.ignoresSafeArea())
        .onSplitLayoutChange($usesSplitLayout)
        // A file shared from another app: same language question and import
        // as one picked with the Import button.
        .onChange(of: imports.sharedFile, initial: true) { _, url in
            guard let url else { return }
            imports.sharedFile = nil
            chooseLanguage(for: url)
        }
        .onChange(of: store.recordings) {
            // The detail deleted its recording. Pushed, it pops itself; side
            // by side there's nothing to pop, so fall back to the empty state.
            if let selectedRecordingID, store.recording(id: selectedRecordingID) == nil {
                self.selectedRecordingID = nil
                isShowingDetail = false
            }
        }
    }

    private var recordingsList: some View {
        List {
            if let job = imports.current {
                ImportProgressRow(job: job) {
                    imports.cancel()
                }
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 7, leading: 24, bottom: 7, trailing: 24))
                .listRowBackground(Color.clear)
            }
            ForEach(filteredRecordings) { recording in
                recordingRow(recording)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(EchoPalette.surface.ignoresSafeArea())
        .navigationTitle("Past Recordings")
        .searchable(text: $searchTerm, prompt: "Search")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    isPickingFile = true
                } label: {
                    Label("Import Audio", systemImage: "square.and.arrow.down")
                }
                .disabled(!imports.canImport)
            }
        }
        .fileImporter(
            isPresented: $isPickingFile,
            allowedContentTypes: [.audio, .movie, .audiovisualContent]
        ) { result in
            switch result {
            case .success(let url): chooseLanguage(for: url)
            case .failure(let error): imports.errorMessage = error.localizedDescription
            }
        }
        .confirmationDialog(
            "What language is the recording in?",
            isPresented: Binding(
                get: { fileAwaitingLanguage != nil },
                set: {
                    // Dismissed without a choice: a shared file's Inbox
                    // copy isn't needed.
                    if !$0, let url = fileAwaitingLanguage {
                        ImportCenter.discardIfShared(url)
                        fileAwaitingLanguage = nil
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            ForEach(importLanguages) { language in
                Button(language.name) {
                    if let url = fileAwaitingLanguage {
                        imports.importFile(at: url, language: language)
                    }
                    fileAwaitingLanguage = nil
                }
            }
            Button("Cancel", role: .cancel) {
                if let url = fileAwaitingLanguage { ImportCenter.discardIfShared(url) }
                fileAwaitingLanguage = nil
            }
        }
        .alert(
            "Rename Recording",
            isPresented: Binding(
                get: { renaming != nil },
                set: { if !$0 { renaming = nil } }
            )
        ) {
            TextField("Title", text: $draftTitle)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if var recording = renaming, !trimmed.isEmpty {
                    recording.title = trimmed
                    store.update(recording)
                }
            }
        }
        .alert(
            "Import Failed",
            isPresented: Binding(
                get: { imports.errorMessage != nil },
                set: { if !$0 { imports.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(imports.errorMessage ?? "")
        }
    }

    /// Languages a file can be transcribed in, the usual one first.
    private var importLanguages: [AppLanguage] {
        let usual = languages.recordingLanguage
        return [usual] + languages.captionLanguages.filter { $0 != usual }
    }

    /// Asks for the file's language when there's a choice to make.
    private func chooseLanguage(for url: URL) {
        if importLanguages.count > 1 {
            fileAwaitingLanguage = url
        } else {
            imports.importFile(at: url, language: languages.recordingLanguage)
        }
    }

    private func recordingRow(_ recording: Recording) -> some View {
        Button {
            selectedRecordingID = recording.id
            isShowingDetail = true
        } label: {
            // Only marked when the list stays on screen next to the
            // recording it opened.
            RecordingCard(
                recording: recording,
                isSelected: usesSplitLayout && recording.id == selectedRecordingID
            )
        }
        .buttonStyle(.plain)
        // Swipe left to share or delete, right to rename. Delete asks first
        // and needs a tap — a full swipe would make losing a transcript a
        // single slip. The same actions sit in the long-press menu.
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button {
                confirmDelete(recording)
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .tint(.red)

            ShareLink(item: recording.exportText, preview: SharePreview(recording.title)) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .tint(EchoPalette.primary)
        }
        .swipeActions(edge: .leading) {
            Button {
                startRenaming(recording)
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            .tint(.orange)
        }
        .contextMenu {
            ShareLink(item: recording.exportText, preview: SharePreview(recording.title)) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            Button {
                UIPasteboard.general.string = recording.exportText
            } label: {
                Label("Copy Transcript", systemImage: "doc.on.doc")
            }
            Button {
                startRenaming(recording)
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            Divider()
            Button(role: .destructive) {
                confirmDelete(recording)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        // On the row, so the confirmation points at the card being deleted.
        .confirmationDialog(
            "Delete this recording?",
            isPresented: Binding(
                get: { pendingDelete?.id == recording.id },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                // Close the confirmation first and delete once it's gone:
                // deleting while it's still dismissing re-shows it for a
                // moment as the card animates out. Animated, so the card
                // slides away and the rest close the gap.
                pendingDelete = nil
                Task {
                    try? await Task.sleep(for: .milliseconds(300))
                    withAnimation(.smooth) {
                        store.delete(recording)
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("“\(recording.title)” and its transcript will be removed from this iPhone.")
        }
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 7, leading: 24, bottom: 7, trailing: 24))
        .listRowBackground(Color.clear)
    }

    /// Asks before deleting, once the swipe or menu it came from has
    /// finished closing: presented sooner, the card sliding back shut takes
    /// the confirmation down with it after a split second.
    private func confirmDelete(_ recording: Recording) {
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            pendingDelete = recording
        }
    }

    private func startRenaming(_ recording: Recording) {
        draftTitle = recording.title
        renaming = recording
    }

    private func detail(for recording: Recording) -> some View {
        IndividualRecordingScreen(recording: recording)
            // The screen seeds its @State from the recording it's given, so
            // picking another one must build a fresh screen rather than
            // reuse the current one's state.
            .id(recording.id)
    }

    /// The split view's column if it ever collapses, mirrored onto
    /// `isShowingDetail` so both layouts share one navigation state.
    private var compactColumn: Binding<NavigationSplitViewColumn> {
        Binding(
            get: { isShowingDetail ? .detail : .sidebar },
            set: { isShowingDetail = $0 == .detail }
        )
    }

    private var showsPushedDetail: Binding<Bool> {
        Binding(
            get: { isShowingDetail && selectedRecording != nil },
            set: { isShowingDetail = $0 }
        )
    }
}

/// The import in progress, drawn as a card at the top of the list until the
/// recording it becomes takes its place.
private struct ImportProgressRow: View {
    let job: ImportCenter.Job
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text(job.isSummarizing ? "Summarizing…" : "Transcribing “\(job.fileName)”")
                    .font(.headline)
                    .foregroundStyle(EchoPalette.textPrimary)
                    .lineLimit(2)
                ProgressView(value: job.isSummarizing ? 1 : job.progress)
                    .tint(EchoPalette.primary)
                Text(job.isSummarizing ? "Almost done" : "\(Int(job.progress * 100))% · keeps going if you leave the app")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button(role: .cancel, action: cancel) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel import")
        }
        .padding(.horizontal, 17)
        .padding(.vertical, 14)
        .background(EchoPalette.fillSecondary, in: EchoCard.shape)
        .accessibilityElement(children: .contain)
    }
}

#Preview {
    let store = RecordingStore()
    PastRecordingScreen()
        .environment(store)
        .environment(ImportCenter(store: store, session: RecordingSession(store: store)))
}
