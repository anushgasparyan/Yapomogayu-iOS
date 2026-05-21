import Foundation
import UIKit
import CryptoKit

@MainActor
class ImageCacheManager: ObservableObject {
    static let shared = ImageCacheManager()

    private let cacheDirectory: URL
    private let memoryCache = NSCache<NSString, UIImage>()
    private let fileManager = FileManager.default
    private var inflightTasks: [String: Task<UIImage?, Never>] = [:]

    private init() {
        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        cacheDirectory = caches.appendingPathComponent("ImageCache", isDirectory: true)

        if !fileManager.fileExists(atPath: cacheDirectory.path) {
            try? fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        }

        memoryCache.countLimit = 200
        memoryCache.totalCostLimit = 100 * 1024 * 1024 // 100 MB
        print("🖼️ [IMG-CACHE] Initialized at \(cacheDirectory.path)")
    }

    private func filename(for urlString: String) -> String {
        let digest = SHA256.hash(data: Data(urlString.utf8))
        let hex = digest.compactMap { String(format: "%02x", $0) }.joined()
        return hex
    }

    func cachedImage(for urlString: String) -> UIImage? {
        let key = filename(for: urlString) as NSString
        if let img = memoryCache.object(forKey: key) {
            return img
        }
        let fileURL = cacheDirectory.appendingPathComponent(key as String)
        if let data = try? Data(contentsOf: fileURL), let img = UIImage(data: data) {
            memoryCache.setObject(img, forKey: key, cost: data.count)
            return img
        }
        return nil
    }

    func loadImage(from urlString: String) async -> UIImage? {
        if let cached = cachedImage(for: urlString) {
            return cached
        }

        if let existing = inflightTasks[urlString] {
            return await existing.value
        }

        let task = Task<UIImage?, Never> { [weak self] in
            guard let self = self, let url = URL(string: urlString) else { return nil }
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                    return nil
                }
                guard let img = UIImage(data: data) else { return nil }
                let key = self.filename(for: urlString)
                let fileURL = self.cacheDirectory.appendingPathComponent(key)
                try? data.write(to: fileURL)
                self.memoryCache.setObject(img, forKey: key as NSString, cost: data.count)
                return img
            } catch {
                print("❌ [IMG-CACHE] Download failed for \(urlString): \(error.localizedDescription)")
                return nil
            }
        }

        inflightTasks[urlString] = task
        let result = await task.value
        inflightTasks[urlString] = nil
        return result
    }

    func clearCache() {
        memoryCache.removeAllObjects()
        if let files = try? fileManager.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil) {
            for f in files { try? fileManager.removeItem(at: f) }
        }
    }
}
