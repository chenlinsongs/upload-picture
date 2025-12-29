import Foundation

// MARK: - 加载文件信息
struct LoadingFileInfo {
    let fileName: String
    let fileSize: Int64
    let fileType: String  // "图片"、"视频"、"Live Photo"
    let startTime: Date
    
    var formattedSize: String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: fileSize)
    }
    
    var loadingDuration: String {
        let duration = Date().timeIntervalSince(startTime)
        return String(format: "%.1f秒", duration)
    }
}





