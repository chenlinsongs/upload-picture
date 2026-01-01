import SwiftUI

struct MediaSectionView: View {
    let files: [FileSystemItem]
    @ObservedObject var viewModel: ServerBrowserViewModel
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
            // 标题（保留水平 padding）- 显示已加载/总数
            HStack {
                Text("图片和视频")
                    .font(.headline)
                if viewModel.totalItems > 0 {
                    Text("(\(files.count)/\(viewModel.totalItems))")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                } else {
                    Text("(\(files.count))")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 16)
            
            // 网格（铺满屏幕宽度）
            LazyVGrid(columns: columns, spacing: spacing) {
                ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                    MediaCard(file: file, viewModel: viewModel, size: cellSize)
                        .onTapGesture {
                            onSelectFile(file)
                        }
                        .onAppear {
                            // 🆕 当滚动到接近末尾时，触发加载更多
                            checkLoadMore(index: index)
                        }
                }
            }
            
            // 🆕 加载更多指示器
            if viewModel.isLoadingMore {
                HStack {
                    Spacer()
                    ProgressView()
                        .padding()
                    Text("加载更多...")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .padding(.vertical, 8)
            } else if viewModel.hasMore {
                // 手动加载更多按钮（备用）
                Button {
                    Task {
                        await viewModel.loadMoreFiles()
                    }
                } label: {
                    HStack {
                        Spacer()
                        Text("加载更多 (\(files.count)/\(viewModel.totalItems))")
                            .font(.subheadline)
                            .foregroundColor(.blue)
                        Spacer()
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }
    
    /// 🆕 检查是否需要加载更多
    private func checkLoadMore(index: Int) {
        // 当滚动到倒数第10个时，开始加载更多
        let threshold = files.count - 10
        if index >= threshold && viewModel.hasMore && !viewModel.isLoadingMore {
            Task {
                await viewModel.loadMoreFiles()
            }
        }
    }
}

struct MediaCard: View {
    let file: FileSystemItem
    let viewModel: ServerBrowserViewModel
    let size: CGFloat
    
    // 🔥 关键：每个 MediaCard 自己管理缩略图状态，不修改 files 数组
    @State private var thumbnail: Image?
    @State private var isLoading = false
    
    var body: some View {
        // 🔥 使用固定尺寸的容器，确保布局稳定
        Color.gray.opacity(0.15)
            .frame(width: size, height: size)
            .overlay {
                // 缩略图（服务端已返回正方形，直接显示）
                if let thumbnail = thumbnail {
                    thumbnail
                        .resizable()
                        .scaledToFill()
                        .frame(width: size, height: size)
                        .clipped()
                } else if isLoading {
                    ProgressView()
                        .tint(.gray)
                } else {
                    Image(systemName: file.typeIcon)
                        .font(.title)
                        .foregroundColor(.gray.opacity(0.5))
                }
            }
            .overlay(alignment: .bottomLeading) {
                // 视频标记 - 左下角
                if file.type == .video {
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
                    .padding(4)
                }
            }
            .overlay(alignment: .topTrailing) {
                // Live Photo标记 - 右上角
                if file.type == .livePhoto {
                    Image(systemName: "livephoto")
                        .font(.system(size: 12))
                        .padding(4)
                        .background(Color.black.opacity(0.65))
                        .foregroundColor(.white)
                        .cornerRadius(3)
                        .padding(4)
                }
            }
            
        .clipped()
        .contentShape(Rectangle())
        .onAppear {
            loadThumbnail()
        }
        .onDisappear {
            // 🔥 关键：当视图滚出屏幕时，释放缩略图内存
            thumbnail = nil
            isLoading = false
        }
    }
    
    /// 🔥 本地加载缩略图（不修改 ViewModel 的 files 数组）
    private func loadThumbnail() {
        // 已有缩略图，不需要加载
        if thumbnail != nil { return }
        
        guard let root = viewModel.selectedRoot else { return }
        
        isLoading = true
        
        Task {
            let cacheKey = "\(root.id)_\(file.id)"
            
            // 从缓存加载
            if let cached = viewModel.getThumbnailFromCache(for: cacheKey) {
                await MainActor.run {
                    self.thumbnail = cached
                    self.isLoading = false
                }
                return
            }
            
            // 从网络加载
            if let loaded = await viewModel.downloadThumbnail(for: file) {
                await MainActor.run {
                    self.thumbnail = loaded
                    self.isLoading = false
                }
            } else {
                await MainActor.run {
                    self.isLoading = false
                }
            }
        }
    }
    
    private func formatDuration(_ seconds: Double) -> String {
        let minutes = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d:%02d", minutes, secs)
    }
}


