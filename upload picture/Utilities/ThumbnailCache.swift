import UIKit

// MARK: - 缩略图缓存管理
class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, UIImage>()
    
    init() {
        // 设置缓存容量限制（激进优化：进一步降低以防止内存溢出）
        cache.countLimit = 50  // 最多缓存50个缩略图
        cache.totalCostLimit = 15 * 1024 * 1024  // 最多15MB内存
    }
    
    func thumbnail(for identifier: String) -> UIImage? {
        return cache.object(forKey: identifier as NSString)
    }
    
    func setThumbnail(_ image: UIImage, for identifier: String) {
        cache.setObject(image, forKey: identifier as NSString)
    }
    
    func clearCache() {
        cache.removeAllObjects()
        print("🗑️ 缩略图缓存已清空")
    }
}





