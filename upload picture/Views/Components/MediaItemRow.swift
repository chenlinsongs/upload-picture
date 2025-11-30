import SwiftUI
import Photos
import AVKit

struct MediaItemRow: View {
    let item: MediaItem
    let index: Int
    let onDelete: () -> Void
    
    var body: some View {
        HStack(spacing: 12) {
            // 序号
            Text("\(index + 1)")
                .font(.headline)
                .foregroundColor(.white)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.blue))
            
            // 缩略图
            Group {
                if let thumbnail = item.thumbnail {
                    thumbnail
                        .resizable()
                        .scaledToFill()
                        .frame(width: 60, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.gray.opacity(0.3))
                        .frame(width: 60, height: 60)
                        .overlay(
                            Image(systemName: item.type == .livePhoto ? "livephoto" : "photo")
                                .foregroundColor(.white)
                        )
                }
            }
            
            // 信息
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    // 类型图标
                    Image(systemName: typeIcon)
                        .foregroundColor(typeColor)
                    
                    Text(typeText)
                        .font(.subheadline)
                        .fontWeight(.medium)
                    
                    Spacer()
                }
                
                // 文件名
                if !item.fileName.isEmpty {
                    Text(item.fileName)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                
                // 时长（如果是视频）
                if let duration = item.duration {
                    Text("时长: \(String(format: "%.1f", duration))秒")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                // 状态
                statusView
            }
            
            // 删除按钮
            if item.uploadStatus == .pending {
                Button(action: onDelete) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.red)
                        .imageScale(.large)
                }
            }
        }
        .padding()
        .background(Color.gray.opacity(0.1))
        .cornerRadius(10)
    }
    
    private var typeIcon: String {
        switch item.type {
        case .image: return "photo"
        case .livePhoto: return "livephoto"
        case .video: return "video"
        }
    }
    
    private var typeColor: Color {
        switch item.type {
        case .image: return .blue
        case .livePhoto: return .purple
        case .video: return .orange
        }
    }
    
    private var typeText: String {
        switch item.type {
        case .image: return "图片"
        case .livePhoto: return "Live Photo"
        case .video: return "视频"
        }
    }
    
    @ViewBuilder
    private var statusView: some View {
        switch item.uploadStatus {
        case .pending:
            Label("等待上传", systemImage: "clock")
                .font(.caption)
                .foregroundColor(.orange)
            
        case .uploading:
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    ProgressView()
                        .scaleEffect(0.8)
                    Text("上传中...")
                        .font(.caption)
                }
                .foregroundColor(.blue)
                
                // 如果有进度信息，显示详细进度
                if item.uploadProgress > 0 {
                    // 进度条
                    ProgressView(value: item.uploadProgress)
                        .progressViewStyle(LinearProgressViewStyle())
                    
                    // 进度百分比和大小
                    HStack {
                        Text("\(Int(item.uploadProgress * 100))%")
                            .font(.caption2)
                        Spacer()
                        if !item.uploadedSize.isEmpty && !item.totalSize.isEmpty {
                            Text("\(item.uploadedSize) / \(item.totalSize)")
                                .font(.caption2)
                        }
                    }
                    .foregroundColor(.secondary)
                    
                    // 速度和时间
                    HStack {
                        if !item.uploadSpeed.isEmpty {
                            Text("速度: \(item.uploadSpeed)")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        if !item.elapsedTime.isEmpty {
                            Text("已用: \(item.elapsedTime)")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                    
                    // 预计剩余时间
                    if !item.estimatedTimeRemaining.isEmpty {
                        Text("预计剩余: \(item.estimatedTimeRemaining)")
                            .font(.caption2)
                            .foregroundColor(.blue)
                    }
                }
            }
            
        case .success:
            Label(item.successMessage, systemImage: item.successMessage == "文件已存在" ? "checkmark.circle" : "checkmark.circle.fill")
                .font(.caption)
                .foregroundColor(item.successMessage == "文件已存在" ? .blue : .green)
            
        case .failed(let error):
            VStack(alignment: .leading, spacing: 2) {
                Label("上传失败", systemImage: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundColor(.red)
                
                Text(error)
                    .font(.caption2)
                    .foregroundColor(.red.opacity(0.8))
                    .lineLimit(2)
            }
        }
    }
}

// MARK: - CustomMediaPicker
