import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var speech: SpeechController
    @EnvironmentObject private var cleaner: TextCleaner

    @Binding var path: [UUID]
    @Binding var showVoice: Bool

    @State private var isImporting = false
    @State private var importError: String?
    @State private var isBrowsing = false
    @State private var showSeries = false
    /// The article waiting to go into a series that is being named.
    @State private var newSeriesArticle: UUID?
    @State private var newSeriesName = ""

    var body: some View {
        List {
            Section {
                if library.articles.isEmpty {
                    ContentUnavailableView {
                        Label("No articles yet", systemImage: "book")
                    } description: {
                        Text("Open a web page, import a PDF or Word file, or paste text. Articles sent from Safari land here automatically.")
                    } actions: {
                        Menu("Add article") { addActions }
                            .buttonStyle(.borderedProminent)
                            // White on the light accent, black on the dark one.
                            .foregroundStyle(Color(.systemBackground))
                    }
                } else {
                    ForEach(library.articles) { article in
                        NavigationLink(value: article.id) {
                            row(article)
                        }
                        .swipeActions(edge: .leading) {
                            if article.audioStarts == nil {
                                Button {
                                    saveAudio(article)
                                } label: {
                                    Label("Save audio", systemImage: "square.and.arrow.down")
                                }
                                .tint(.accentColor)
                            }
                        }
                        .contextMenu { seriesMenu(article) }
                    }
                    .onDelete(perform: delete)
                }
            } footer: {
                Text(speech.handoffDescription)
            }

            if let loadError = library.loadError {
                Section {
                    Text(loadError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Lectern")
        .navigationSubtitle("Offline Read Aloud")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    showVoice = true
                } label: {
                    Image(systemName: speech.isReady ? "waveform.circle.fill" : "waveform")
                }
                .accessibilityLabel("Settings")
            }

            ToolbarItem(placement: .topBarLeading) {
                Button {
                    showSeries = true
                } label: {
                    Image(systemName: "list.bullet")
                }
                .accessibilityLabel("Series")
            }

            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    addActions
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add an article")
            }
        }
        .sheet(isPresented: $isBrowsing) {
            WebBrowserView { page in
                if let article = library.add(
                    title: page.title,
                    byline: page.byline,
                    text: page.text,
                    url: page.url,
                    source: page.source
                ) {
                    path = [article.id]
                }
            }
        }
        .sheet(isPresented: $showSeries) {
            SeriesListView()
        }
        .alert("New series", isPresented: Binding(
            get: { newSeriesArticle != nil },
            set: { presented in if !presented { newSeriesArticle = nil } }
        )) {
            TextField("Name", text: $newSeriesName)
            Button("Create") {
                library.addSeries(named: newSeriesName, with: newSeriesArticle)
            }
            Button("Cancel", role: .cancel) {}
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: DocumentImporter.readableTypes
        ) { (result: Result<URL, Error>) in
            handleFileImport(result)
        }
        .alert("Import problem", isPresented: Binding(
            get: { importError != nil },
            set: { presented in if !presented { importError = nil } }
        )) {
            Button("OK", role: .cancel) { importError = nil }
        } message: {
            Text(importError ?? "Unknown error.")
        }
    }

    @ViewBuilder
    private var addActions: some View {
        Button {
            isBrowsing = true
        } label: {
            Label("Open web page", systemImage: "globe")
        }

        Button {
            isImporting = true
        } label: {
            Label("Import PDF or Word file", systemImage: "doc.badge.plus")
        }

        Button {
            speech.importClipboard()
        } label: {
            Label("Paste text from clipboard", systemImage: "doc.on.clipboard")
        }
    }

    private func seriesMenu(_ article: Article) -> some View {
        Menu {
            ForEach(library.series) { series in
                Toggle(series.name, isOn: Binding(
                    get: { series.articleIDs.contains(article.id) },
                    set: { isMember in
                        var changed = series
                        changed.articleIDs.removeAll { $0 == article.id }
                        if isMember { changed.articleIDs.append(article.id) }
                        library.update(changed)
                    }
                ))
            }
            Button {
                newSeriesName = ""
                newSeriesArticle = article.id
            } label: {
                Label("New series…", systemImage: "plus")
            }
        } label: {
            Label("Add to series", systemImage: "text.badge.plus")
        }
    }

    private func saveAudio(_ article: Article) {
        let chunks = ReadingText.chunks(from: library.text(for: article))
        if !speech.isReady {
            speech.exportError = "The voice is not loaded yet. Check Voice settings, then swipe again."
        } else if (speech.export != nil && !speech.isAutoExport) || cleaner.job != nil {
            speech.exportError = "Lectern is busy with another article. Swipe again when it finishes."
        } else if chunks.isEmpty {
            speech.exportError = "The saved text for this article is missing."
        } else {
            speech.exportAudio(article, chunks: chunks, into: library)
        }
    }

    /// Audio keeps playing outside the reader, so deleting has to stop it.
    private func delete(at offsets: IndexSet) {
        let ids = offsets.map { library.articles[$0].id }
        if let id = speech.export?.articleID, ids.contains(id) { speech.cancelExport() }
        if let id = speech.articleID, ids.contains(id) { speech.pause() }
        library.delete(at: offsets)
    }

    private func row(_ article: Article) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(article.displayTitle)
                .font(.headline)
                .lineLimit(2)

            HStack(spacing: 6) {
                if article.audioStarts != nil {
                    Image(systemName: "headphones")
                        .accessibilityLabel("Saved audio")
                }
                Text(article.hostLabel)
                Text("·")
                if let export = speech.export, export.articleID == article.id {
                    Text("Saving audio \(Int(export.progress * 100))%, keep app open")
                } else {
                    Text(article.progressLabel)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private func handleFileImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            do {
                let document = try DocumentImporter.load(from: url)
                guard let article = library.add(
                    title: document.title,
                    text: document.text,
                    source: document.source
                ) else {
                    importError = "No readable text was found in \(url.lastPathComponent)."
                    return
                }
                path = [article.id]
            } catch {
                importError = error.localizedDescription
            }
        case .failure(let error):
            importError = error.localizedDescription
        }
    }
}

#Preview {
    NavigationStack {
        LibraryView(path: .constant([UUID]()), showVoice: .constant(false))
            .environmentObject(LibraryStore())
            .environmentObject(SpeechController())
            .environmentObject(TextCleaner())
    }
}
