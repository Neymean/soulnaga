import SwiftUI
import SwiftData

struct ReaderTarget: Identifiable {
    let id = UUID()
    /// Индекс в массиве глав по возрастанию.
    let index: Int
}

struct MangaDetailView: View {
    let source: any MangaSource
    let manga: MangaSummary

    @Environment(\.modelContext) private var context
    @Query private var libraryMatches: [LibraryItem]
    @Query private var progress: [ReadingProgress]

    @State private var details: MangaDetails?
    /// Новые сверху.
    @State private var chapters: [Chapter] = []
    @State private var isLoading = true
    @State private var errorText: String?
    @State private var descriptionExpanded = false
    @State private var readerTarget: ReaderTarget?

    init(source: any MangaSource, manga: MangaSummary) {
        self.source = source
        self.manga = manga
        let key = manga.key
        _libraryMatches = Query(filter: #Predicate<LibraryItem> { $0.key == key })
        _progress = Query(filter: #Predicate<ReadingProgress> { $0.mangaKey == key })
    }

    private var summary: MangaSummary { details?.summary ?? manga }
    private var inLibrary: Bool { !libraryMatches.isEmpty }
    private var ascending: [Chapter] { chapters.reversed() }

    private var progressByChapter: [String: ReadingProgress] {
        Dictionary(progress.map { ($0.chapterID, $0) }, uniquingKeysWith: { a, _ in a })
    }

    var body: some View {
        List {
            Section {
                header
                    .listRowSeparator(.hidden)
            }

            if let errorText {
                Section {
                    ErrorBanner(message: errorText) { Task { await load() } }
                }
            }

            Section {
                if isLoading && chapters.isEmpty {
                    HStack { Spacer(); ProgressView(); Spacer() }
                } else if chapters.isEmpty && errorText == nil {
                    Text("Глав нет. Для MangaDex проверьте языки в настройках.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(chapters.enumerated()), id: \.element.id) { offset, chapter in
                    Button {
                        readerTarget = ReaderTarget(index: chapters.count - 1 - offset)
                    } label: {
                        ChapterRow(chapter: chapter, progress: progressByChapter[chapter.id])
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        let isRead = progressByChapter[chapter.id]?.isRead == true
                        Button {
                            ProgressStore.setRead(!isRead, manga: summary, chapter: chapter, in: context)
                        } label: {
                            Label(isRead ? "Не прочитано" : "Прочитано",
                                  systemImage: isRead ? "eye.slash" : "eye")
                        }
                        .tint(isRead ? .gray : .blue)
                    }
                    .contextMenu {
                        Button {
                            markPreviousAsRead(fromDescendingIndex: offset)
                        } label: {
                            Label("Отметить эту и предыдущие прочитанными", systemImage: "checkmark.circle")
                        }
                    }
                }
            } header: {
                if !chapters.isEmpty { Text("Главы: \(chapters.count)") }
            }
        }
        .listStyle(.plain)
        .navigationTitle(summary.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: toggleLibrary) {
                    Image(systemName: inLibrary ? "heart.fill" : "heart")
                }
                .accessibilityLabel(inLibrary ? "Убрать из библиотеки" : "Добавить в библиотеку")
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .fullScreenCover(item: $readerTarget) { target in
            ReaderView(source: source, manga: summary, chapters: ascending, startIndex: target.index)
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                CoverImage(url: summary.coverURL, sourceID: source.id)
                    .frame(width: 110)
                VStack(alignment: .leading, spacing: 6) {
                    Text(summary.title)
                        .font(.title3.bold())
                        .lineLimit(4)
                    if let authors = details?.authors, !authors.isEmpty {
                        Text(authors.joined(separator: ", "))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if let status = details?.status, status != .unknown {
                        Label(status.localized, systemImage: "clock")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Label(source.name, systemImage: source.iconSystemName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Button(action: continueReading) {
                    Label(continueTitle, systemImage: "book")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(chapters.isEmpty)

                Button(action: toggleLibrary) {
                    Label(inLibrary ? "В библиотеке" : "В библиотеку",
                          systemImage: inLibrary ? "checkmark" : "plus")
                }
                .buttonStyle(.bordered)
            }

            if let description = details?.description, !description.isEmpty {
                Text(markdown(description))
                    .font(.callout)
                    .lineLimit(descriptionExpanded ? nil : 4)
                    .onTapGesture { withAnimation { descriptionExpanded.toggle() } }
            }

            if let tags = details?.tags, !tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(tags, id: \.self) { tag in
                            Text(tag)
                                .font(.caption)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(Color.secondary.opacity(0.15)))
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func markdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    // MARK: - Логика

    /// Индекс (по возрастанию) главы, с которой продолжить.
    private var continueIndex: Int? {
        guard !chapters.isEmpty else { return nil }
        let asc = ascending
        let latest = progress.max { $0.updatedAt < $1.updatedAt }
        if let latest, let index = asc.firstIndex(where: { $0.id == latest.chapterID }) {
            if latest.isRead && index + 1 < asc.count { return index + 1 }
            return index
        }
        return 0
    }

    private var continueTitle: String {
        guard let index = continueIndex else { return "Читать" }
        let chapter = ascending[index]
        let numberText = chapter.number.map { "гл. \(Chapter.format($0))" } ?? chapter.displayTitle
        return progress.isEmpty ? "Начать: \(numberText)" : "Продолжить: \(numberText)"
    }

    private func continueReading() {
        guard let index = continueIndex else { return }
        readerTarget = ReaderTarget(index: index)
    }

    private func toggleLibrary() {
        if let item = libraryMatches.first {
            context.delete(item)
        } else {
            context.insert(LibraryItem(summary: summary))
        }
        try? context.save()
    }

    private func markPreviousAsRead(fromDescendingIndex offset: Int) {
        for chapter in chapters[offset...] {
            let item = ProgressStore.upsert(manga: summary, chapter: chapter, in: context)
            item.isRead = true
        }
        try? context.save()
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            async let detailsTask = source.details(for: manga)
            async let chaptersTask = source.chapters(for: manga)
            let (loadedDetails, loadedChapters) = try await (detailsTask, chaptersTask)
            details = loadedDetails
            chapters = loadedChapters
            libraryMatches.first?.update(from: loadedDetails.summary)
        } catch {
            if !isCancellation(error) { errorText = error.localizedDescription }
        }
        isLoading = false
    }
}

struct ChapterRow: View {
    let chapter: Chapter
    let progress: ReadingProgress?

    private var isRead: Bool { progress?.isRead == true }

    private var subtitle: String {
        var parts: [String] = []
        if let scanlator = chapter.scanlator, !scanlator.isEmpty { parts.append(scanlator) }
        if let lang = chapter.language { parts.append(lang.uppercased()) }
        if let date = chapter.publishedAt {
            parts.append(date.formatted(date: .abbreviated, time: .omitted))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(chapter.displayTitle)
                    .font(.body)
                    .lineLimit(2)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            if let progress, !progress.isRead, progress.pageCount > 0 {
                Text("стр. \(progress.page + 1)/\(progress.pageCount)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.blue)
            } else if isRead {
                Image(systemName: "checkmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .opacity(isRead ? 0.5 : 1)
        .contentShape(Rectangle())
    }
}
