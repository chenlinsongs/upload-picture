import Foundation
import SwiftUI

/// 媒体根目录模型
struct MediaRoot: Identifiable, Codable {
    let id: String
    let name: String
    let icon: String
    let description: String?
    let itemCount: Int?
    let totalSize: Int64?
    let lastModified: Int64?  // 改为Int64，接收毫秒时间戳
    let readonly: Bool
    let thumbnailUrl: String?
    
    // 客户端状态（不参与序列化）
    var coverImage: Image?
    var isLoading: Bool = false
    
    enum CodingKeys: String, CodingKey {
        case id, name, icon, description
        case itemCount, totalSize, lastModified, readonly, thumbnailUrl
    }
    
    // 转换为Date
    var lastModifiedDate: Date? {
        guard let timestamp = lastModified else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(timestamp) / 1000.0)
    }
    
    // 格式化大小
    var formattedSize: String {
        guard let size = totalSize else { return "" }
        return ByteCountFormatter.string(
            fromByteCount: size,
            countStyle: .file
        )
    }
    
    // 格式化数量
    var formattedCount: String {
        guard let count = itemCount else { return "" }
        return "\(count) 项"
    }
}

