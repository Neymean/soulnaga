import SwiftUI

/// Загружает картинку через ImagePipeline и отдаёт её в `content`.
struct LoadedImage<Content: View, Placeholder: View, Failure: View>: View {
    let page: PageRef?
    let targetWidth: CGFloat
    let content: (UIImage) -> Content
    let placeholder: () -> Placeholder
    let failure: (@escaping () -> Void) -> Failure

    @State private var image: UIImage?
    @State private var loadedKey: String?
    @State private var failed = false
    @State private var attempt = 0

    private var url: URL? { page?.url }

    init(page: PageRef?, targetWidth: CGFloat,
         @ViewBuilder content: @escaping (UIImage) -> Content,
         @ViewBuilder placeholder: @escaping () -> Placeholder,
         @ViewBuilder failure: @escaping (_ retry: @escaping () -> Void) -> Failure) {
        self.page = page
        self.targetWidth = targetWidth
        self.content = content
        self.placeholder = placeholder
        self.failure = failure
    }

    private var taskKey: String { "\(url?.absoluteString ?? "-")#\(attempt)" }

    var body: some View {
        ZStack {
            if let image, loadedKey == url?.absoluteString {
                content(image)
                    .transition(.opacity)
            } else if failed || url == nil {
                failure {
                    failed = false
                    attempt += 1
                }
            } else {
                placeholder()
            }
        }
        .animation(.easeOut(duration: 0.25), value: loadedKey)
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

extension LoadedImage where Failure == RetryButton {
    /// Вариант с кнопкой «Повторить» (для страниц читалки).
    init(page: PageRef?, targetWidth: CGFloat,
         @ViewBuilder content: @escaping (UIImage) -> Content,
         @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.init(page: page, targetWidth: targetWidth, content: content, placeholder: placeholder) { retry in
            RetryButton(action: retry)
        }
    }
}

struct RetryButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Повторить", systemImage: "arrow.clockwise")
                .font(.caption)
        }
        .buttonStyle(.bordered)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Заглушка обложки: градиент и первая буква названия.
struct CoverPlaceholder: View {
    var title: String?
    var showsRetry = false

    private var initial: String {
        guard let first = title?.trimmingCharacters(in: .whitespaces).first else { return "" }
        return String(first).uppercased()
    }

    /// Стабильный оттенок для каждого названия, чтобы заглушки были разными.
    private var hue: Double {
        let sum = (title ?? "").unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return Double(sum % 360) / 360
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hue: hue, saturation: 0.45, brightness: 0.32),
                                    Color(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 0.18)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if !initial.isEmpty {
                Text(initial)
                    .font(.system(size: 44, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white.opacity(0.22))
            } else {
                Image(systemName: "photo")
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.3))
            }
            if showsRetry {
                Image(systemName: "arrow.clockwise")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(7)
                    .background(.black.opacity(0.35), in: Circle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(8)
            }
        }
    }
}

/// Обложка 2:3 со скруглением, шиммером при загрузке и аккуратной заглушкой при ошибке.
struct CoverImage: View {
    let url: URL?
    let sourceID: String
    var title: String?
    var cornerRadius: CGFloat = Theme.coverRadius
    var targetWidth: CGFloat = 400

    var body: some View {
        Rectangle()
            .fill(Theme.surface)
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                LoadedImage(page: SourceRegistry.shared.imageRef(url, sourceID: sourceID), targetWidth: targetWidth) { image in
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } placeholder: {
                    Theme.surface.shimmering()
                } failure: { retry in
                    CoverPlaceholder(title: title, showsRetry: url != nil)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: retry)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(0.06), lineWidth: 1)
            }
    }
}

/// Картинка без фиксированных пропорций (фон шапки, превью серий).
struct RemoteImage: View {
    let url: URL?
    let sourceID: String
    var targetWidth: CGFloat = 400

    var body: some View {
        LoadedImage(page: SourceRegistry.shared.imageRef(url, sourceID: sourceID), targetWidth: targetWidth) { image in
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } placeholder: {
            Theme.surface
        } failure: { _ in
            Theme.surface
        }
    }
}

/// Карточка тайтла: обложка, название и необязательная подпись/прогресс.
struct MangaGridCell: View {
    let title: String
    let coverURL: URL?
    let sourceID: String
    var subtitle: String?
    /// 0…1 — полоска прогресса поверх обложки.
    var progress: Double?
    var badge: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            CoverImage(url: coverURL, sourceID: sourceID, title: title)
                .overlay(alignment: .bottom) {
                    if let progress, progress > 0.01 {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.black.opacity(0.45))
                                Capsule().fill(Theme.gradient)
                                    .frame(width: max(6, geo.size.width * min(progress, 1)))
                            }
                        }
                        .frame(height: 4)
                        .padding(8)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let badge, !badge.isEmpty {
                        Text(badge)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(.ultraThinMaterial.opacity(0.9), in: Capsule())
                            .environment(\.colorScheme, .dark)
                            .padding(7)
                    }
                }
                .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}

let mangaGridColumns = [GridItem(.adaptive(minimum: 108), spacing: 14, alignment: .top)]

struct ErrorBanner: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.title2)
                .foregroundStyle(Theme.accent)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(action: retry) {
                Label("Повторить", systemImage: "arrow.clockwise")
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .padding(.horizontal, 16)
    }
}
