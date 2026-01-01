import SwiftUI

struct MediaSectionView: View {
    let files: [FileSystemItem]
    let viewModel: ServerBrowserViewModel
    let onSelectFile: (FileSystemItem) -> Void
    
    // 使用固定尺寸的列，间距为 1（类似系统相册的紧凑布局）
    private let spacing: CGFloat = 1
    private let columnCount: CGFloat = 3
    
    // 计算每个单元格的尺寸（正方形）
    private var cellSize: CGFloat {
        // 屏幕宽度减去列间距，再除以列数
        let totalSpacing = spacing * (columnCount - 1)
        return floor((UIScreen.main.bounds.width - totalSpacing) / columnCount)
    }
    
    private var columns: [GridItem] {
        Array(repeating: GridItem(.fixed(cellSize), spacing: spacing), count: Int(columnCount))
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 标题（保留水平 padding）
            Text("图片和视频 (\(files.count))")
                .font(.headline)
                .padding(.horizontal, 16)
            
            // 网格（铺满屏幕宽度）
            LazyVGrid(columns: columns, spacing: spacing) {
                ForEach(files) { file in
                    MediaCard(file: file, viewModel: viewModel, size: cellSize)
                        .onTapGesture {
                            onSelectFile(file)
                        }
                }
            }
        }
    }
}

struct MediaCard: View {
    let file: FileSystemItem
    let viewModel: ServerBrowserViewModel
    let size: CGFloat
    
    var body: some View {
        ZStack {
            // 缩略图（服务端已返回正方形，直接显示）
            if let thumbnail = file.thumbnailImage {
                thumbnail
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipped()
            } else if file.isLoading {
                Color.gray.opacity(0.15)
                ProgressView()
                    .tint(.gray)
            } else {
                Color.gray.opacity(0.15)
                Image(systemName: file.typeIcon)
                    .font(.title)
                    .foregroundColor(.gray.opacity(0.5))
            }
            
            // 视频标记 - 左下角
            if file.type == .video {
                VStack {
                    Spacer()
                    HStack {
                        HStack(spacing: 2) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 10))
                            if let duration = file.duration {
                                Text(formatDuration(duration))
                                    .font(.system(size: 10, weight: .medium))
                            }
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.65))
                        .foregroundColor(.white)
                        .cornerRadius(3)
                        Spacer()
                    }
                    .padding(4)
                }
            }
            
            // Live Photo标记 - 右上角
            if file.type == .livePhoto {
                VStack {
                    HStack {
                        Spacer()
                        Image(systemName: "livephoto")
                            .font(.system(size: 12))
                            .padding(4)
                            .background(Color.black.opacity(0.65))
                            .foregroundColor(.white)
                            .cornerRadius(3)
                            .padding(4)
                    }
                    Spacer()
                }
            }
        }
        .frame(width: size, height: size)
        .clipped()
        .contentShape(Rectangle())
        .onAppear {
            viewModel.loadThumbnailForFile(file)
        }
        .onDisappear {
            // 🔥 关键：当视图滚出屏幕时，释放缩略图内存
            // 下次 onAppear 时会从磁盘缓存重新加载
            viewModel.releaseThumbnailForFile(file)
        }
    }
    
    private func formatDuration(_ seconds: Double) -> String {
        let minutes = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d:%02d", minutes, secs)
    }
}


