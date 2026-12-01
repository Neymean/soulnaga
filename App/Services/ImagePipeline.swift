import UIKit
import ImageIO

enum ImageError: LocalizedError {
    case decodeFailed
    var errorDescription: String? { "Не удалось открыть изображение" }
}

/// Загрузка картинок с памятью-кэшем и даунсемплингом (чтобы длинные вебтун-страницы
/// не съедали сотни мегабайт RAM). Дисковый кэш — URLCache в HTTPClient.
final class ImagePipeline {
    static let shared = ImagePipeline()

    private let cache = NSCache<NSString, UIImage>()

    init() {
        cache.totalCostLimit = 200 << 20
    }

    private func cacheKey(_ url: URL, _ width: CGFloat) -> NSString {
        "\(url.absoluteString)#\(Int(width))" as NSString
    }

    func cachedImage(for url: URL, targetWidth: CGFloat) -> UIImage? {
        cache.object(forKey: cacheKey(url, targetWidth))
    }

    func image(for url: URL, targetWidth: CGFloat) async throws -> UIImage {
        let key = cacheKey(url, targetWidth)
        if let cached = cache.object(forKey: key) { return cached }

        let data: Data
        if url.isFileURL {
            data = try Data(contentsOf: url)
        } else {
            data = try await HTTPClient.shared.data(from: url)
        }
        try Task.checkCancellation()

        guard let image = Self.downsample(data: data, targetWidth: targetWidth) else {
            throw ImageError.decodeFailed
        }
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        cache.setObject(image, forKey: key, cost: cost)
        return image
    }

    func clear() {
        cache.removeAllObjects()
    }

    /// Уменьшает картинку так, чтобы её ширина не превышала `targetWidth` пикселей.
    static func downsample(data: Data, targetWidth: CGFloat) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0
        else {
            return UIImage(data: data)
        }

        let scale = (targetWidth > 0 && width > targetWidth) ? Double(targetWidth) / width : 1
        let maxPixel = max(width, height) * scale

        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as [CFString: Any] as CFDictionary

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cgImage)
    }
}
