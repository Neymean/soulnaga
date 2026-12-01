import SwiftUI
import SwiftData

/// Ширина, до которой уменьшаются страницы (в пикселях).
let readerPageWidth: CGFloat = 1600

struct ReaderView: View {
    let source: any MangaSource
    let manga: MangaSummary
    /// Главы по возрастанию.
    let chapters: [Chapter]

    @State private var index: Int
    @State private var pages: [PageRef] = []
    /// 0..<pages.count — страницы, pages.count — экран «конец главы».
    @State private var page = 0
    @State private var jumpRequest: Int?
    @State private var isLoading = true
    @State private var errorText: String?
    @State private var showOverlay = false

    @AppStorage(AppSettings.Key.readerMode) private var modeRaw = ReaderMode.paged.rawValue
    @AppStorage(AppSettings.Key.readerRTL) private var rtl = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    init(source: any MangaSource, manga: MangaSummary, chapters: [Chapter], startIndex: Int) {
        self.source = source
        self.manga = manga
        self.chapters = chapters
        _index = State(initialValue: min(max(startIndex, 0), max(chapters.count - 1, 0)))
    }

    private var chapter: Chapter { chapters[index] }
    private var mode: ReaderMode { ReaderMode(rawValue: modeRaw) ?? .paged }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if chapters.isEmpty {
                Text("Нет глав").foregroundStyle(.white)
            } else {
                content
                    .id("\(chapter.id)-\(modeRaw)-\(rtl)")
            }

            if showOverlay && !chapters.isEmpty {
                overlay
                    .transition(.opacity)
            }
        }
        .environment(\.colorScheme, .dark)
        .statusBarHidden(!showOverlay)
        .persistentSystemOverlays(showOverlay ? .automatic : .hidden)
        .animation(.easeInOut(duration: 0.2), value: showOverlay)
        .task(id: chapters.isEmpty ? "" : chapter.id) { await loadChapter() }
        .onChange(of: page) { _, newValue in saveProgress(page: newValue) }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading {
            ProgressView().tint(.white)
        } else if let errorText {
            VStack(spacing: 16) {
                Text(errorText).multilineTextAlignment(.center)
                Button("Повторить") { Task { await loadChapter() } }
                    .buttonStyle(.borderedProminent)
                Button("Закрыть") { dismiss() }
            }
            .foregroundStyle(.white)
            .padding()
        } else {
            switch mode {
            case .paged:
                PagedReader(pages: pages, page: $page, rtl: rtl, onTap: handleTap,
                            footer: AnyView(endOfChapter))
            case .vertical:
                VerticalReader(pages: pages, page: $page, initialPage: page, jumpRequest: $jumpRequest,
                               onTap: { showOverlay.toggle() }, footer: AnyView(endOfChapter))
            }
        }
    }

    // MARK: - Overlay

    private var displayPage: Int { min(page, max(pages.count - 1, 0)) }

    private var overlay: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.title3.weight(.semibold))
                        .frame(width: 36, height: 36)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(manga.title).font(.headline).lineLimit(1)
                    Text(chapter.displayTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Menu {
                    Picker("Режим", selection: $modeRaw) {
                        ForEach(ReaderMode.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    if mode == .paged {
                        Toggle("Справа налево (манга)", isOn: $rtl)
                    }
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.title3)
                        .frame(width: 36, height: 36)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)

            Spacer()

            VStack(spacing: 8) {
                if pages.count > 1 {
                    Slider(
                        value: Binding(
                            get: { Double(displayPage) },
                            set: { newValue in
                                page = Int(newValue.rounded())
                                jumpRequest = page
                            }
                        ),
                        in: 0...Double(pages.count - 1),
                        step: 1
                    )
                    .environment(\.layoutDirection, rtl && mode == .paged ? .rightToLeft : .leftToRight)
                }
                HStack {
                    Button { goToChapter(index - 1) } label: {
                        Label("Пред.", systemImage: "chevron.backward")
                    }
                    .disabled(index == 0)
                    Spacer()
                    if !pages.isEmpty {
                        Text("\(displayPage + 1) / \(pages.count)")
                            .font(.callout)
                            .monospacedDigit()
                    }
                    Spacer()
                    Button { goToChapter(index + 1) } label: {
                        Label("След.", systemImage: "chevron.forward")
                            .labelStyle(TrailingIconLabelStyle())
                    }
                    .disabled(index + 1 >= chapters.count)
                }
            }
            .padding()
            .background(.ultraThinMaterial)
        }
    }

    private var endOfChapter: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle")
                .font(.largeTitle)
            Text("Конец главы").font(.headline)
            Text(chapter.displayTitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if index + 1 < chapters.count {
                Button {
                    goToChapter(index + 1)
                } label: {
                    Text("Следующая: \(chapters[index + 1].displayTitle)")
                        .lineLimit(2)
                }
                .buttonStyle(.borderedProminent)
            } else {
                Text("Это последняя доступная глава")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Button("Закрыть читалку") { dismiss() }
                .buttonStyle(.bordered)
        }
        .foregroundStyle(.white)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Действия

    /// x — координата тапа от 0 до 1 по ширине экрана.
    private func handleTap(_ x: CGFloat) {
        if x < 0.3 {
            turnPage(rtl ? 1 : -1)
        } else if x > 0.7 {
            turnPage(rtl ? -1 : 1)
        } else {
            showOverlay.toggle()
        }
    }

    private func turnPage(_ delta: Int) {
        let target = page + delta
        guard target >= 0, target <= pages.count else { return }
        if showOverlay { showOverlay = false }
        withAnimation(.easeInOut(duration: 0.2)) { page = target }
    }

    private func goToChapter(_ newIndex: Int) {
        guard chapters.indices.contains(newIndex) else { return }
        index = newIndex
    }

    private func loadChapter() async {
        guard !chapters.isEmpty else { return }
        isLoading = true
        errorText = nil
        pages = []
        do {
            let loaded = try await source.pages(for: chapter)
            let saved = ProgressStore.progress(forChapterKey: chapter.key, in: context)
            var startPage = 0
            if let saved, !saved.isRead, saved.page < loaded.count {
                startPage = saved.page
            }
            pages = loaded
            if page == startPage {
                saveProgress(page: startPage)
            } else {
                page = startPage
            }
            isLoading = false
        } catch {
            if !isCancellation(error) {
                errorText = error.localizedDescription
                isLoading = false
            }
        }
    }

    private func saveProgress(page: Int) {
        guard !pages.isEmpty, !chapters.isEmpty else { return }
        let clamped = min(max(page, 0), pages.count - 1)
        let item = ProgressStore.upsert(manga: manga, chapter: chapter, in: context)
        item.page = clamped
        item.pageCount = pages.count
        item.chapterTitle = chapter.displayTitle
        item.updatedAt = .now
        if page >= pages.count - 1 { item.isRead = true }
        ProgressStore.libraryItem(forMangaKey: manga.key, in: context)?.lastReadAt = .now
        try? context.save()
    }
}

private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon
        }
    }
}

// MARK: - Постраничный режим

struct PagedReader: View {
    let pages: [PageRef]
    @Binding var page: Int
    let rtl: Bool
    let onTap: (CGFloat) -> Void
    let footer: AnyView

    var body: some View {
        let order = Array(0...pages.count)
        let displayOrder = rtl ? Array(order.reversed()) : order

        TabView(selection: $page) {
            ForEach(displayOrder, id: \.self) { i in
                Group {
                    if i < pages.count {
                        LoadedImage(page: pages[i], targetWidth: readerPageWidth) { image in
                            ZoomableImage(image: image, onTap: onTap)
                        } placeholder: {
                            ProgressView()
                                .tint(.white)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(Rectangle())
                                .onTapGesture { onTap(0.5) }
                        }
                    } else {
                        footer
                    }
                }
                .tag(i)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .ignoresSafeArea()
        .task(id: page) {
            // Предзагрузка следующих страниц.
            for i in stride(from: page + 1, to: min(page + 3, pages.count), by: 1) {
                _ = try? await ImagePipeline.shared.image(for: pages[i], targetWidth: readerPageWidth)
            }
        }
    }
}

// MARK: - Лента (вебтун)

struct VerticalReader: View {
    let pages: [PageRef]
    @Binding var page: Int
    let initialPage: Int
    @Binding var jumpRequest: Int?
    let onTap: () -> Void
    let footer: AnyView

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(pages.indices, id: \.self) { i in
                        LoadedImage(page: pages[i], targetWidth: readerPageWidth) { image in
                            Image(uiImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: .infinity)
                        } placeholder: {
                            ProgressView()
                                .tint(.white)
                                .frame(maxWidth: .infinity, minHeight: 500)
                        }
                        .frame(maxWidth: .infinity, minHeight: 120)
                        .id(i)
                        .onAppear { page = i }
                    }
                    footer
                        .frame(minHeight: 360)
                        .id(pages.count)
                        .onAppear { page = pages.count }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { onTap() }
            .onAppear {
                if initialPage > 0 {
                    DispatchQueue.main.async { proxy.scrollTo(initialPage, anchor: .top) }
                }
            }
            .onChange(of: jumpRequest) { _, target in
                guard let target else { return }
                proxy.scrollTo(target, anchor: .top)
                jumpRequest = nil
            }
        }
        .ignoresSafeArea(edges: .bottom)
    }
}
