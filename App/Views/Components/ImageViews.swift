import SwiftUI

/// Загружает картинку через ImagePipeline и отдаёт её в `content`.
struct LoadedImage<Content: View, Placeholder: View>: View {
    let page: PageRef?
    let targetWidth: CGFloat
    let content: (UIImage) -> Content
    let placeholder: () -> Placeholder

    @State private var image: UIImage?
    @State private var loadedKey: String?
    @State private var failed = false
    @State private var attempt = 0

    private var url: URL? { page?.url }

    init(page: PageRef?, targetWidth: CGFloat,
         @ViewBuilder content: @escaping (UIImage) -> Content,
         @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.page = page
        self.targetWidth = targetWidth
        self.content = content
        self.placeholder = placeholder
    }

    private var taskKey: String { "\(url?.absoluteString ?? "-")#\(attempt)" }

    var body: some View {
        ZStack {
            if let image, loadedKey == url?.absoluteString {
                content(image)
            } else if failed {
                Button {
                    failed = false
                    attempt += 1
                } label: {
                    Label("Повторить", systemImage: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if url == nil {
                Image(systemName: "photo")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                placeholder()
            }
        }
        .task(id: taskKey) { await load() }
    }

    private func load() async {
        guard let page else { return }
        let url = page.url
        if let cached = ImagePipeline.shared.cachedImage(for: url, targetWidth: targetWidth) {
            image = cached
            loadedKey = url.absoluteString
            return
        }
        do {
            let loaded = try await ImagePipeline.shared.image(for: page, targetWidth: targetWidth)
            image = loaded
            loadedKey = url.absoluteString
            failed = false
        } catch {
            if !isCancellation(error) { failed = true }
        }
    }
}

struct CoverImage: View {
    let url: URL?
    let sourceID: String

    var body: some View {
        Rectangle()
            .fill(Color.secondary.opacity(0.15))
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                LoadedImage(page: SourceRegistry.shared.imageRef(url, sourceID: sourceID), targetWidth: 400) { image in
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } placeholder: {
                    ProgressView()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct MangaGridCell: View {
    let title: String
    let coverURL: URL?
    let sourceID: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverImage(url: coverURL, sourceID: sourceID)
            Text(title)
                .font(.caption)
                .fontWeight(.medium)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}

let mangaGridColumns = [GridItem(.adaptive(minimum: 105), spacing: 12, alignment: .top)]

struct ErrorBanner: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title2)
                .foregroundStyle(.orange)
            Text(message)
                .font(.callout)
                .multilineTextAlignment(.center)
            Button("Повторить", action: retry)
                .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity)
        .padding()
    }
}
