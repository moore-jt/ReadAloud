import SwiftUI

struct SeriesListView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var isNaming = false
    @State private var name = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach(library.series) { series in
                    NavigationLink(value: series.id) {
                        LabeledContent(series.name, value: "\(series.articleIDs.count)")
                    }
                }
                .onDelete { library.deleteSeries(at: $0) }

                Button {
                    name = ""
                    isNaming = true
                } label: {
                    Label("New series", systemImage: "plus")
                }
            }
            .navigationTitle("Series")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: UUID.self) { id in
                SeriesDetailView(seriesID: id, close: { dismiss() })
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("New series", isPresented: $isNaming) {
                TextField("Name", text: $name)
                Button("Create") { library.addSeries(named: name) }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}

private struct SeriesDetailView: View {
    let seriesID: UUID
    let close: () -> Void

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var speech: SpeechController
    @EnvironmentObject private var chapters: ChapterLoader

    var body: some View {
        if let series = library.series.first(where: { $0.id == seriesID }) {
            content(series)
        }
    }

    private func content(_ series: Series) -> some View {
        List {
            Section {
                Button {
                    speech.play(series, in: library)
                    close()
                } label: {
                    Label("Play series", systemImage: "play.fill")
                }
                .disabled(!series.articleIDs.contains { library.article($0)?.audioStarts != nil })
            } footer: {
                Text("Audio is prepared while Lectern is on screen. Articles without it are skipped.")
            }

            Section("Articles") {
                if series.articleIDs.isEmpty {
                    Text("Long-press an article in the library to add it.")
                        .foregroundStyle(.secondary)
                }
                ForEach(series.articleIDs, id: \.self) { id in
                    if let article = library.article(id) {
                        row(article, in: series)
                    }
                }
                .onMove { from, to in
                    var changed = series
                    changed.articleIDs.move(fromOffsets: from, toOffset: to)
                    library.update(changed)
                }
                .onDelete { offsets in
                    var changed = series
                    changed.articleIDs.remove(atOffsets: offsets)
                    library.update(changed)
                }
            }

            Section {
                Toggle("Load new chapters", isOn: Binding(
                    get: { series.loadsChapters },
                    set: { value in
                        var changed = series
                        changed.autoLoad = value
                        library.update(changed)
                    }
                ))
                Button {
                    chapters.loadAhead(in: library, only: series.id)
                } label: {
                    Label("Check for a new chapter now", systemImage: "arrow.clockwise")
                }
                .disabled(chapters.loading != nil)

                if chapters.loading == series.id {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Loading chapters…")
                            .foregroundStyle(.secondary)
                    }
                } else if let result = chapters.status[series.id] {
                    Text(result)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Web chapters")
            } footer: {
                Text("Follows the Next Chapter link of the last article. Automatic loading also needs the switch in Settings; Check now works either way.")
            }

            Section("Name") {
                TextField("Name", text: binding(series, \.name))
            }

            Section {
                TextField("Website, such as example.com", text: binding(series, \.site))
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Title words, separated by commas", text: binding(series, \.titleWords))
            } header: {
                Text("Add new articles automatically")
            } footer: {
                Text("A new article joins if it comes from this website or its title has any of these words.")
            }
        }
        .navigationTitle(series.name)
        .toolbar { EditButton() }
    }

    private func row(_ article: Article, in series: Series) -> some View {
        Button {
            speech.play(series, from: article.id, in: library)
            close()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(article.displayTitle)
                    .lineLimit(2)
                Text(status(article))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.primary)
        .disabled(article.audioStarts == nil)
    }

    private func status(_ article: Article) -> String {
        if let export = speech.export, export.articleID == article.id {
            return "Preparing audio \(Int(export.progress * 100))%"
        }
        if article.isFinished { return "Finished" }
        return article.audioStarts == nil ? "Waiting for audio" : "Ready"
    }

    private func binding(_ series: Series, _ field: WritableKeyPath<Series, String>) -> Binding<String> {
        Binding(
            get: { series[keyPath: field] },
            set: { value in
                var changed = series
                changed[keyPath: field] = value
                library.update(changed)
            }
        )
    }
}
