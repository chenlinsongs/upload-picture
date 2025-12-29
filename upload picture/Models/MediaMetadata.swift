import Foundation
import Photos

// MARK: - 媒体元数据
struct MediaMetadata {
    let fileName: String
    let fileSize: Int64
    let duration: TimeInterval?
    let pixelWidth: Int
    let pixelHeight: Int
    let creationDate: Date?
    let mediaType: PHAssetMediaType
    let isLivePhoto: Bool
    
    // 格式化文件大小
    var formattedFileSize: String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: fileSize)
    }
    
    // 格式化时长
    var formattedDuration: String? {
        guard let duration = duration else { return nil }
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
    
    // 从 PHAsset 快速提取元数据
    static func extract(from asset: PHAsset, fileName: String) -> MediaMetadata {
        let resources = PHAssetResource.assetResources(for: asset)
        let fileSize = resources.first?.value(forKey: "fileSize") as? Int64 ?? 0
        
        return MediaMetadata(
            fileName: fileName,
            fileSize: fileSize,
            duration: asset.mediaType == .video ? asset.duration : nil,
            pixelWidth: asset.pixelWidth,
            pixelHeight: asset.pixelHeight,
            creationDate: asset.creationDate,
            mediaType: asset.mediaType,
            isLivePhoto: asset.mediaSubtypes.contains(.photoLive)
        )
    }
}

// MARK: - Live Photo 完整元数据
struct LivePhotoCompleteMetadata: Codable {
    let imageMetadata: EXIFHelper.CompleteMetadata
    let videoMetadata: VideoMetadataHelper.CompleteMetadata
}





