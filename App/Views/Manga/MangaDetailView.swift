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
    @State private var oldestFirst = false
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
            TitleHeader(summary: summary,
                        kind: .manga,
                        sourceName: source.name,
                        meta: metaItems,
                        primaryTitle: continueTitle,
                        primaryEnabled: !chapters.isEmpty,
                        primaryAction: continueReading,
                        inLibrary: inLibrary,
                        toggleLibrary: toggleLibrary,
                        description: details?.description.flatMap { $0.isEmpty ? nil : markdown($0) },
                        tags: details?.tags ?? [])
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

            if let errorText {
                ErrorBanner(message: errorText) { Task { await load() } }
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            Section {
                if isLoading && chapters.isEmpty {
                    HStack { Spacer(); ProgressView(); Spacer() }
                        .padding(.vertical, 20)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } else if chapters.isEmpty && errorText == nil {
                    Text("Глав нет. Для MangaDex проверьте языки в настройках.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                ForEach(displayedChapters) { chapter in
                    let offset = chapters.firstIndex(where: { $0.id == chapter.id }) ?? 0
                    Button {
                        readerTarget = ReaderTarget(index: chapters.count - 1 - offset)
                    } label: {
                        ChapterRow(chapter: chapter, progress: progressByChapter[chapter.id],
                                   isNext: !progress.isEmpty && nextChapterID == chapter.id)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(Color.white.opacity(0.06))
                    .swipeActions(edge: .trailing) {
                        let isRead = progressByChapter[chapter.id]?.isRead == true
                        Button {
                            ProgressStore.setRead(!isRead, manga: summary, chapter: chapter, in: context)
                        } label: {
                            Label(isRead ? "Не прочитано" : "Прочитано",
                                  systemImage: isRead ? "eye.slash" : "eye")
                        }
                        .tint(isRead ? .gray : Theme.accent)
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
                if !chapters.isEmpty {
                    HStack {
                        Text("Главы")
                            .font(.title3.bold())
                            .foregroundStyle(.primary)
                        Text("\(chapters.count)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            withAnimation { oldestFirst.toggle() }
                        } label: {
                            Label(oldestFirst ? "С первой" : "С последней",
                                  systemImage: "arrow.up.arrow.down")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .textCase(nil)
                    .padding(.vertical, 6)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .themedBackground()
        .navigationTitle(summary.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .fullScreenCover(item: $readerTarget) { target in
            ReaderView(source: source, manga: summary, chapters: ascending, startIndex: target.index)
        }
    }

    private var displayedChapters: [Chapter] {
        oldestFirst ? ascending : chapters
    }

    private var nextChapterID: String? {
        continueIndex.map { ascending[$0].id }
    }

    private var metaItems: [(icon: String, text: String)] {
        var items: [(icon: String, text: String)] = []
        if let status = details?.status, status != .unknown {
            items.append(("clock", status.localized))
        }
        if let authors = details?.authors, !authors.isEmpty {
            items.append(("person", authors.prefix(2).joined(separator: ", ")))
        }
        if !chapters.isEmpty {
            let read = progress.filter(\.isRead).count
            if read > 0 { items.append(("checkmark", "Прочитано \(read) из \(chapters.count)")) }
        }
        return items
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
    var isNext = false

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
        HStack(spacing: 12) {
            Circle()
                .fill(isNext ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(isRead ? Color.clear : Theme.accent.opacity(0.9)))
                .frame(width: 8, height: 8)
                .overlay {
                    if isRead { Circle().strokeBorder(Color.secondary.opacity(0.5), lineWidth: 1) }
                }

            VStack(alignment: .leading, spacing: 3) {
                Text(chapter.displayTitle)
                    .font(.body.weight(isNext ? .semibold : .regular))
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
                Text("\(progress.page + 1)/\(progress.pageCount)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Theme.accent.opacity(0.15), in: Capsule())
            } else if isRead {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .opacity(isRead ? 0.5 : 1)
        .contentShape(Rectangle())
    }
}
