import ImageIO
import UIKit

/// Загрузчик картинок новостей: только https, редиректы запрещены,
/// лимит тела 5 МБ по потоку, даунсемпл до ~1080px, LRU-кэш 4 МБ.
/// Голый AsyncImage не годился: редиректы разрешены системой, без лимита и кэша.
enum RemoteImageCache {
    static let maxBytes = 5 * 1024 * 1024

    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        // Лимит и cost считаются в байтах декодированных пикселей (RGBA).
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    private static let client: URLSession = {
        // Редиректы запрещены: картинка ВК не должна утаскивать приложение
        // по цепочке на произвольные адреса.
        URLSession(
            configuration: URLSessionConfiguration.ephemeral,
            delegate: RedirectBlocker(),
            delegateQueue: nil
        )
    }()

    static func load(_ urlString: String) async -> UIImage? {
        guard let url = URL(string: urlString),
              url.scheme?.lowercased() == "https"
        else { return nil }
        if let cached = cache.object(forKey: urlString as NSString) { return cached }
        guard let data = await download(url), let image = downsample(data) else { return nil }
        let scale = image.scale
        // Декодированный кадр занимает ~4 байта на пиксель (RGBA): cost
        // должен быть в тех же единицах, что и totalCostLimit.
        let cost = Int(image.size.width * scale) * Int(image.size.height * scale) * 4
        cache.setObject(image, forKey: urlString as NSString, cost: cost)
        return image
    }

    private static func download(_ url: URL) async -> Data? {
        guard let (stream, response) = try? await client.bytes(from: url) else { return nil }
        // Content-Length может отсутствовать (chunked): ограничиваем сам поток.
        if response.expectedContentLength > maxBytes { return nil }
        var data = Data()
        data.reserveCapacity(128 * 1024)
        do {
            for try await byte in stream {
                data.append(byte)
                if data.count > maxBytes { return nil }
            }
        } catch {
            return nil
        }
        return data
    }

    /// Декод с даунсемплом: большое пост-фото не должно раздувать память.
    private static func downsample(_ data: Data) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1080,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    private final class RedirectBlocker: NSObject, URLSessionDataDelegate {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}
