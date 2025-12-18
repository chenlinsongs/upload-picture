import SwiftUI
import AVKit

struct ImageDetailView: View {
    let file: FileSystemItem
    @ObservedObject var viewModel: ServerBrowserViewModel
    @Environment(\.dismiss) var dismiss
    
    @State private var fullImage: Image?
    @State private var videoURL: URL?
    @State private var player: AVPlayer? // 🔥 持久化的播放器实例，避免重复创建
    @State private var isLoading = false
    @State private var loadProgress: Double = 0.0
    @State private var loadSpeed: Double = 0.0 // 加载速率 (字节/秒)
    @State private var loadedBytes: Int64 = 0 // 已加载字节
    @State private var totalBytes: Int64 = 0 // 总字节数
    @State private var scale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var isDownloading = false
    @State private var downloadProgress: Double = 0.0
    @State private var downloadSpeed: Double = 0.0 // 下载速率 (字节/秒)
    @State private var downloadedBytes: Int64 = 0 // 已下载字节
    @State private var downloadTotalBytes: Int64 = 0 // 下载总字节数
    @State private var showSuccessAlert = false
    
    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                
                // 主内容区域（不受下载进度影响）
                Group {
                    if file.type == .video {
                        // 视频播放器
                        if let player = player {
                            VideoPlayer(player: player)
                                .ignoresSafeArea()
                                .id(videoURL) // 🔥 使用 videoURL 作为 id，而不是重新创建 player
                        } else if isLoading {
                            VStack(spacing: 20) {
                                ProgressView("加载视频中...")
                                    .foregroundColor(.white)
                                
                                // 进度条
                                VStack(spacing: 8) {
                                    ProgressView(value: loadProgress, total: 1.0)
                                        .progressViewStyle(LinearProgressViewStyle(tint: .white))
                                        .frame(width: 200)
                                    
                                    Text("\(Int(loadProgress * 100))%")
                                        .foregroundColor(.white)
                                        .font(.caption)
                                    
                                    // 显示详细信息
                                    if totalBytes > 0 {
                                        HStack(spacing: 8) {
                                            Text("\(formatBytes(loadedBytes)) / \(formatBytes(totalBytes))")
                                                .foregroundColor(.white.opacity(0.8))
                                                .font(.caption2)
                                            
                                            if loadSpeed > 0 {
                                                Text("•")
                                                    .foregroundColor(.white.opacity(0.8))
                                                    .font(.caption2)
                                                Text("\(formatSpeed(loadSpeed))")
                                                    .foregroundColor(.white.opacity(0.8))
                                                    .font(.caption2)
                                            }
                                        }
                                    }
                                }
                            }
                        } else if let thumbnail = file.thumbnailImage {
                            thumbnail
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .blur(radius: 10)
                        }
                    } else {
                    // 图片显示
                    if let image = fullImage {
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .scaleEffect(scale)
                            .offset(offset)
                            .gesture(
                                MagnificationGesture()
                                    .onChanged { value in
                                        scale = value
                                    }
                            )
                            .gesture(
                                DragGesture()
                                    .onChanged { value in
                                        offset = value.translation
                                    }
                                    .onEnded { _ in
                                        withAnimation {
                                            offset = .zero
                                        }
                                    }
                            )
                    } else if isLoading {
                        VStack(spacing: 20) {
                            ProgressView("加载图片中...")
                                .foregroundColor(.white)
                            
                            // 进度条
                            if loadProgress > 0 {
                                VStack(spacing: 8) {
                                    ProgressView(value: loadProgress, total: 1.0)
                                        .progressViewStyle(LinearProgressViewStyle(tint: .white))
                                        .frame(width: 200)
                                    
                                    Text("\(Int(loadProgress * 100))%")
                                        .foregroundColor(.white)
                                        .font(.caption)
                                    
                                    // 显示详细信息
                                    if totalBytes > 0 {
                                        HStack(spacing: 8) {
                                            Text("\(formatBytes(loadedBytes)) / \(formatBytes(totalBytes))")
                                                .foregroundColor(.white.opacity(0.8))
                                                .font(.caption2)
                                            
                                            if loadSpeed > 0 {
                                                Text("•")
                                                    .foregroundColor(.white.opacity(0.8))
                                                    .font(.caption2)
                                                Text("\(formatSpeed(loadSpeed))")
                                                    .foregroundColor(.white.opacity(0.8))
                                                    .font(.caption2)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    } else if let thumbnail = file.thumbnailImage {
                        thumbnail
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .blur(radius: 10)
                    }
                }
                }
                
                // 🔥 下载进度覆盖层（独立层级，不影响视频播放器）
                if isDownloading {
                    VStack {
                        Spacer()
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 12) {
                                ProgressView()
                                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                                
                                Text("下载中...")
                                    .foregroundColor(.white)
                                
                                Spacer()
                                
                                Text("\(Int(downloadProgress * 100))%")
                                    .foregroundColor(.white)
                                    .font(.headline)
                            }
                            
                            // 显示详细信息
                            if downloadTotalBytes > 0 {
                                HStack {
                                    Text("\(formatBytes(downloadedBytes)) / \(formatBytes(downloadTotalBytes))")
                                        .foregroundColor(.white.opacity(0.8))
                                        .font(.caption)
                                    
                                    Spacer()
                                    
                                    if downloadSpeed > 0 {
                                        Text("\(formatSpeed(downloadSpeed))")
                                            .foregroundColor(.white.opacity(0.8))
                                            .font(.caption)
                                    }
                                }
                            }
                        }
                        .padding()
                        .background(Color.black.opacity(0.8))
                        .cornerRadius(12)
                        .padding()
                    }
                    .allowsHitTesting(false) // 🔥 不拦截用户交互
                }
            }
            .navigationTitle(file.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") {
                        dismiss()
                    }
                    .foregroundColor(.white)
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task {
                            await downloadAndSave()
                        }
                    } label: {
                        Image(systemName: isDownloading ? "arrow.down.circle.fill" : "square.and.arrow.down")
                    }
                    .foregroundColor(.white)
                    .disabled(isDownloading)
                    .opacity(isDownloading ? 0.5 : 1.0)
                }
            }
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black.opacity(0.8), for: .navigationBar)
        }
        .task {
            if file.type == .video {
                await loadVideo()
            } else {
                await loadFullImage()
            }
        }
        .onDisappear {
            // 🔥 重要：清理临时视频文件
            cleanupTempVideo()
        }
        .alert("保存成功", isPresented: $showSuccessAlert) {
            Button("好的", role: .cancel) { }
        } message: {
            Text("\(file.type == .video ? "视频" : "图片")已保存到相册")
        }
    }
    
    private func loadFullImage() async {
        isLoading = true
        loadProgress = 0.0
        loadedBytes = 0
        totalBytes = 0
        loadSpeed = 0.0
        defer { isLoading = false }
        
        do {
            // 使用ViewModel提供的下载方法（带进度和详细信息）
            let data = try await viewModel.loadFullImage(
                file: file,
                progressHandler: { progress in
                    self.loadProgress = progress
                },
                detailHandler: { loaded, total, speed in
                    self.loadedBytes = loaded
                    self.totalBytes = total
                    self.loadSpeed = speed
                }
            )
            
            if let uiImage = UIImage(data: data) {
                fullImage = Image(uiImage: uiImage)
            }
        } catch {
            print("加载原图失败: \(error)")
        }
    }
    
    private func loadVideo() async {
        isLoading = true
        loadProgress = 0.0
        loadedBytes = 0
        totalBytes = 0
        loadSpeed = 0.0
        defer { isLoading = false }
        
        do {
            // 下载视频数据（会使用缓存，带进度和详细信息）
            let data = try await viewModel.loadFullImage(
                file: file,
                progressHandler: { progress in
                    self.loadProgress = progress
                },
                detailHandler: { loaded, total, speed in
                    self.loadedBytes = loaded
                    self.totalBytes = total
                    self.loadSpeed = speed
                }
            )
            
            // 写入临时文件（AVPlayer 需要文件 URL）
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(file.name.components(separatedBy: ".").last ?? "mp4")
            
            try data.write(to: tempURL)
            videoURL = tempURL
            
            // 🔥 创建播放器实例（只创建一次）
            await MainActor.run {
                if player == nil {
                    player = AVPlayer(url: tempURL)
                    print("✅ 创建视频播放器: \(file.name)")
                }
            }
            
            print("✅ 视频加载成功: \(file.name)")
        } catch {
            print("❌ 加载视频失败: \(error)")
        }
    }
    
    private func cleanupTempVideo() {
        // 🔥 停止并清理播放器
        if let player = player {
            player.pause()
            player.replaceCurrentItem(with: nil)
            self.player = nil
            print("🧹 清理视频播放器")
        }
        
        // 清理临时视频文件（如果存在）
        if let url = videoURL {
            try? FileManager.default.removeItem(at: url)
            print("🧹 清理临时视频文件: \(url.lastPathComponent)")
        }
    }
    
    private func downloadAndSave() async {
        isDownloading = true
        downloadProgress = 0.0
        downloadedBytes = 0
        downloadTotalBytes = 0
        downloadSpeed = 0.0
        defer { isDownloading = false }
        
        do {
            // 🔥 优化：优先使用已缓存的数据（带进度和详细信息）
            let data = try await viewModel.loadFullImage(
                file: file,
                progressHandler: { progress in
                    self.downloadProgress = progress
                },
                detailHandler: { loaded, total, speed in
                    self.downloadedBytes = loaded
                    self.downloadTotalBytes = total
                    self.downloadSpeed = speed
                }
            )
            
            // 直接保存到相册（不再重新下载）
            await viewModel.saveToPhotoLibraryDirect(data: data, fileName: file.name, fileType: file.type)
            
            // 检查是否有错误
            if viewModel.errorMessage == nil {
                showSuccessAlert = true
            }
        } catch {
            print("❌ 下载保存失败: \(error)")
            viewModel.errorMessage = "保存失败: \(error.localizedDescription)"
        }
    }
    
    // MARK: - 格式化方法
    
    /// 格式化字节数为可读字符串
    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: bytes)
    }
    
    /// 格式化速率为可读字符串
    private func formatSpeed(_ bytesPerSecond: Double) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: Int64(bytesPerSecond)) + "/s"
    }
}

