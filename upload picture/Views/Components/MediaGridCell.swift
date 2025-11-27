import SwiftUI
import Photos

struct MediaGridCell: View {
    let asset: PHAsset
    let thumbnail: UIImage?
    let isSelected: Bool
    let onTap: () -> Void
    
    var body: some View {
        Button(action: onTap) {
            ZStack(alignment: .topTrailing) {
                // 缩略图
                Group {
                    if let thumbnail = thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Rectangle()
                            .fill(Color.gray.opacity(0.3))
                            .overlay(
                                ProgressView()
                                    .scaleEffect(0.8)
                            )
                    }
                }
                .frame(width: UIScreen.main.bounds.width / 3 - 4, height: UIScreen.main.bounds.width / 3 - 4)
                .clipped()
                
                // 媒体类型标识
                VStack {
                    Spacer()
                    HStack {
                        if asset.mediaType == .video {
                            HStack(spacing: 2) {
                                Image(systemName: "video.fill")
                                    .font(.caption2)
                                Text(formatDuration(asset.duration))
                                    .font(.caption2)
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.6))
                            .clipShape(Capsule())
                            .padding(4)
                        }
                        Spacer()
                    }
                }
                
                // 选中标识
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundColor(isSelected ? .blue : .white)
                    .background(
                        Circle()
                            .fill(isSelected ? Color.white : Color.clear)
                            .frame(width: 20, height: 20)
                    )
                    .padding(8)
            }
        }
        .buttonStyle(PlainButtonStyle())
        .overlay(
            RoundedRectangle(cornerRadius: 0)
                .stroke(isSelected ? Color.blue : Color.clear, lineWidth: 3)
        )
    }
    
    private func formatDuration(_ duration: TimeInterval) -> String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}


