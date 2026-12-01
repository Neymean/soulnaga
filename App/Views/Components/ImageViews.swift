import SwiftUI

/// Загружает картинку через ImagePipeline и отдаёт её в `content`.
struct LoadedImage<Content: View, Placeholder: View>: View {
    let url: URL?
    let targetWidth: CGFloat
    let content: (UIImage) -> Content
    let placeholder: () -> Placeholder

    @State private var image: UIImage?
    @State private var loadedKey: String?
    @State private var failed = false
    @State private var attempt = 0

    init(url: URL?, targetWidth: CGFloat,
         @ViewBuilder content: @escaping (UIImage) -> Content,
         @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.url = url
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
        guard let url else { return }
        if let cached = ImagePipeline.shared.cachedImage(for: url, targetWidth: targetWidth) {
            image = cached
            loadedKey = url.absoluteString
            return
        }
        do {
            let loaded = try await ImagePipeline.shared.image(for: url, targetWidth: targetWidth)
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

    var body: some View {
        Rectangle()
            .fill(Color.secondary.opacity(0.15))
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                LoadedImage(url: url, targetWidth: 400) { image in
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

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverImage(url: coverURL)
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
