import Foundation
import SwiftUI
import UIKit

/// 服务器媒体缓存管理
class ServerMediaCache {
    // 内存缓存
    private let memoryCache = NSCache<NSString, UIImage>()
    
    // 磁盘缓存目录
    private let diskCacheURL: URL
    
    init() {
        let cacheDir = FileManager.default.urls(
            for: .cachesDirectory,
            in: .userDomainMask
        )[0]
        
        diskCacheURL = cacheDir.appendingPathComponent("ServerMedia", isDirectory: true)
        
        // 创建目录
        try? FileManager.default.createDirectory(
            at: diskCacheURL,
            withIntermediateDirectories: true
        )
        
        // 配置内存缓存（降低限制，防止内存溢出）
        memoryCache.countLimit = 30  // 最多30张（屏幕可见约9-12张）
        memoryCache.totalCostLimit = 20 * 1024 * 1024  // 20MB
    }
    
    // MARK: - 缩略图缓存
    
    func getThumbnail(for key: String) -> Image? {
        // 先查内存
        if let uiImage = memoryCache.object(forKey: key as NSString) {
            return Image(uiImage: uiImage)
        }
        
        // 再查磁盘（同步读取，快速且不造成线程爆炸）
        let fileURL = thumbnailURL(for: key)
        guard let data = try? Data(contentsOf: fileURL),
              let uiImage = UIImage(data: data) else {
            return nil
        }
        
        // 放入内存缓存
        memoryCache.setObject(uiImage, forKey: key as NSString)
        return Image(uiImage: uiImage)
    }
    
    /// 🔥 新版：直接缓存原始 Data（避免 Image 转换导致尺寸变化）
    func cacheThumbnailData(_ data: Data, for key: String) {
        guard let uiImage = UIImage(data: data) else { return }
        
        // 内存缓存
        memoryCache.setObject(uiImage, forKey: key as NSString)
        
        // 磁盘缓存（直接保存原始数据，不做任何转换）
        let thumbnailDir = diskCacheURL.appendingPathComponent("thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: thumbnailDir, withIntermediateDirectories: true)
        
        let safeKey = key.replacingOccurrences(of: "/", with: "_")
                        .replacingOccurrences(of: ":", with: "-")
        let fileURL = thumbnailDir.appendingPathComponent("\(safeKey).jpg")
        
        try? data.write(to: fileURL)
    }
    
    /// 旧版：通过 SwiftUI Image 缓存（保留兼容，但可能导致尺寸变化）
    func cacheThumbnail(_ image: Image, for key: String) {
        guard let uiImage = image.asUIImage() else { return }
        
        // 内存缓存
        memoryCache.setObject(uiImage, forKey: key as NSString)
        
        // 磁盘缓存
        let thumbnailDir = diskCacheURL.appendingPathComponent("thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: thumbnailDir, withIntermediateDirectories: true)
        
        let safeKey = key.replacingOccurrences(of: "/", with: "_")
                        .replacingOccurrences(of: ":", with: "-")
        let fileURL = thumbnailDir.appendingPathComponent("\(safeKey).jpg")
        
        if let data = uiImage.jpegData(compressionQuality: 0.8) {
            try? data.write(to: fileURL)
        }
    }
    
    private func thumbnailURL(for key: String) -> URL {
        // 将key转换为安全的文件名（替换路径分隔符）
        let safeKey = key.replacingOccurrences(of: "/", with: "_")
                        .replacingOccurrences(of: ":", with: "-")
        
        return diskCacheURL
            .appendingPathComponent("thumbnails", isDirectory: true)
            .appendingPathComponent("\(safeKey).jpg")
    }
    
    // MARK: - 原图缓存（Data 格式）
    
    func getFullImage(for key: String) -> Data? {
        let fileURL = fullImageURL(for: key)
        return try? Data(contentsOf: fileURL)
    }
    
    func cacheFullImage(_ data: Data, for key: String) {
        let fullImageDir = diskCacheURL.appendingPathComponent("fullImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: fullImageDir, withIntermediateDirectories: true)
        
        // 将key转换为安全的文件名
        let safeKey = key.replacingOccurrences(of: "/", with: "_")
                        .replacingOccurrences(of: ":", with: "-")
        let fileURL = fullImageDir.appendingPathComponent("\(safeKey).dat")
        
        try? data.write(to: fileURL)
    }
    
    private func fullImageURL(for key: String) -> URL {
        // 将key转换为安全的文件名
        let safeKey = key.replacingOccurrences(of: "/", with: "_")
                        .replacingOccurrences(of: ":", with: "-")
        
        return diskCacheURL
            .appendingPathComponent("fullImages", isDirectory: true)
            .appendingPathComponent("\(safeKey).dat")
    }
    
    // MARK: - Live Photo 缓存
    
    /// 获取缓存的 Live Photo 数据（图片和视频）
    func getLivePhoto(for key: String) -> (imageData: Data, videoData: Data)? {
        let livePhotoDir = diskCacheURL.appendingPathComponent("livePhotos", isDirectory: true)
        let safeKey = key.replacingOccurrences(of: "/", with: "_")
                        .replacingOccurrences(of: ":", with: "-")
        
        let imageURL = livePhotoDir.appendingPathComponent("\(safeKey)_image.dat")
        let videoURL = livePhotoDir.appendingPathComponent("\(safeKey)_video.dat")
        
        guard let imageData = try? Data(contentsOf: imageURL),
              let videoData = try? Data(contentsOf: videoURL) else {
            return nil
        }
        
        return (imageData, videoData)
    }
    
    /// 缓存 Live Photo 数据（图片和视频）
    func cacheLivePhoto(imageData: Data, videoData: Data, for key: String) {
        let livePhotoDir = diskCacheURL.appendingPathComponent("livePhotos", isDirectory: true)
        try? FileManager.default.createDirectory(at: livePhotoDir, withIntermediateDirectories: true)
        
        let safeKey = key.replacingOccurrences(of: "/", with: "_")
                        .replacingOccurrences(of: ":", with: "-")
        
        let imageURL = livePhotoDir.appendingPathComponent("\(safeKey)_image.dat")
        let videoURL = livePhotoDir.appendingPathComponent("\(safeKey)_video.dat")
        
        try? imageData.write(to: imageURL)
        try? videoData.write(to: videoURL)
    }
    
    /// 检查 Live Photo 是否已缓存
    func hasLivePhotoCache(for key: String) -> Bool {
        return getLivePhoto(for: key) != nil
    }
    
    // MARK: - 根目录封面缓存
    
    func getRootCover(rootId: String) -> Image? {
        let key = "root_\(rootId)"
        return getThumbnail(for: key)
    }
    
    func cacheRootCover(_ image: Image, rootId: String) {
        let key = "root_\(rootId)"
        cacheThumbnail(image, for: key)
    }
    
    // MARK: - 清理
    
    func clearMemoryCache() {
        memoryCache.removeAllObjects()
    }
    
    func clearDiskCache() {
        try? FileManager.default.removeItem(at: diskCacheURL)
        try? FileManager.default.createDirectory(
            at: diskCacheURL,
            withIntermediateDirectories: true
        )
    }
    
    func getCacheSize() -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: diskCacheURL,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else {
            return 0
        }
        
        var totalSize: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let resourceValues = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
               let fileSize = resourceValues.fileSize {
                totalSize += Int64(fileSize)
            }
        }
        
        return totalSize
    }
}

// MARK: - Image Extension

extension Image {
    func asUIImage() -> UIImage? {
        let controller = UIHostingController(rootView: self)
        let view = controller.view
        
        let targetSize = controller.view.intrinsicContentSize
        view?.bounds = CGRect(origin: .zero, size: targetSize)
        view?.backgroundColor = .clear
        
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        return renderer.image { _ in
            view?.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
        }
    }
}


