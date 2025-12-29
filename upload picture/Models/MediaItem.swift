import SwiftUI
import Photos
import PhotosUI

// MARK: - MediaItem 数据模型
struct MediaItem: Identifiable {
    let id = UUID()
    let type: MediaType
    var thumbnail: Image?
    var data: Data?
    var url: URL?
    var duration: Double?
    var uploadStatus: UploadStatus = .pending
    var uploadProgress: Double = 0
    
    // 文件信息
    var fileName: String = ""  // 原始文件名
    var fileSize: Int64 = 0  // 文件大小（字节）
    var creationDate: Date?  // 🔑 原始创建时间（从PHAsset获取，不是临时文件时间）
    
    // Live Photo 相关数据
    var livePhotoImageData: Data?
    var livePhotoVideoURL: URL?
    
    // 延迟加载相关（批量上传优化）
    var photoPickerItem: PhotosPickerItem?  // 保存原始 PhotosPickerItem，用于延迟加载完整数据
    var asset: PHAsset?  // 保存 PHAsset 引用，用于 Live Photo
    var isDataLoaded: Bool = false  // 标记是否已加载完整数据
    
    // 上传进度详情
    var uploadSpeed: String = ""
    var uploadedSize: String = ""
    var totalSize: String = ""
    var estimatedTimeRemaining: String = ""
    var elapsedTime: String = ""
    
    // 成功状态消息（用于区分"上传成功"和"文件已存在"）
    var successMessage: String = "上传成功"
    
    enum MediaType {
        case image
        case livePhoto
        case video
    }
    
    enum UploadStatus: Equatable {
        case pending
        case uploading
        case success
        case failed(String)
        
        // 自定义相等性比较
        static func == (lhs: UploadStatus, rhs: UploadStatus) -> Bool {
            switch (lhs, rhs) {
            case (.pending, .pending),
                 (.uploading, .uploading),
                 (.success, .success):
                return true
            case (.failed, .failed):
                return true
            default:
                return false
            }
        }
    }
}





