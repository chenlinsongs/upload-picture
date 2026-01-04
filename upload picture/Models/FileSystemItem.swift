import Foundation
import SwiftUI

/// 文件系统项类型
enum FileSystemItemType: String, Codable {
    case folder
    case image
    case video
    case livePhoto = "livephoto"  // 🔥 服务端返回的是小写
}

/// 文件系统项（文件夹或文件）
struct FileSystemItem: Identifiable, Codable {
    let id: String
    let type: FileSystemItemType
    let name: String
    let path: String
    let modifiedDate: Int64?  // 改为Int64，接收毫秒时间戳
    
    // 文件夹特有属性
    var itemCount: Int?
    var totalSize: Int64?
    
    // 文件特有属性
    var fileSize: Int64?
    var thumbnailUrl: String?
    var fullUrl: String?
    var width: Int?
    var height: Int?
    var duration: Double?
    var creationDate: Int64?  // 改为Int64，接收毫秒时间戳
    var hasEXIF: Bool?
    
    // 🔥 Live Photo 特有属性
    var videoUrl: String?       // Live Photo 的视频下载地址
    var imageFileName: String?  // 原始图片文件名
    var videoFileName: String?  // 原始视频文件名
    
    // 客户端状态（不参与序列化）
    var thumbnailImage: Image?
    var isLoading: Bool = false
    var downloadProgress: Double = 0
    
    enum CodingKeys: String, CodingKey {
        case id, type, name, path, modifiedDate
        case itemCount, totalSize
        case fileSize, thumbnailUrl, fullUrl
        case width, height, duration, creationDate, hasEXIF
        case videoUrl, imageFileName, videoFileName  // 🔥 Live Photo 字段
    }
    
    // 是否是文件夹
    var isFolder: Bool {
        type == .folder
    }
    
    // 是否是媒体文件
    var isMediaFile: Bool {
        type == .image || type == .video || type == .livePhoto
    }
    
    // 文件类型图标
    var typeIcon: String {
        switch type {
        case .folder: return "folder.fill"
        case .image: return "photo"
        case .video: return "video.fill"
        case .livePhoto: return "livephoto"
        }
    }
    
    // 格式化大小
    var formattedSize: String {
        let size = fileSize ?? totalSize ?? 0
        return ByteCountFormatter.string(
            fromByteCount: size,
            countStyle: .file
        )
    }
    
    // 尺寸
    var dimensions: CGSize? {
        guard let w = width, let h = height else { return nil }
        return CGSize(width: w, height: h)
    }
    
    // 转换为Date
    var modifiedDateAsDate: Date? {
        guard let timestamp = modifiedDate else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(timestamp) / 1000.0)
    }
    
    var creationDateAsDate: Date? {
        guard let timestamp = creationDate else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(timestamp) / 1000.0)
    }
}

