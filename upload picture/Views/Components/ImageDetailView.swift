import SwiftUI
import AVKit
import Combine
import Photos
import PhotosUI

struct ImageDetailView: View {
    let file: FileSystemItem
    @ObservedObject var viewModel: ServerBrowserViewModel
    @Environment(\.dismiss) var dismiss
    
    @State private var fullImage: Image?
    @State private var videoURL: URL?
    @State private var player: AVPlayer? // 🔥 持久化的播放器实例，避免重复创建
    @State private var isLoading = false
    
    // 🔥 Live Photo 相关状态
    @State private var livePhoto: PHLivePhoto?
    @State private var livePhotoImageURL: URL?
    @State private var livePhotoVideoURL: URL?
    @State private var livePhotoProgress: Double = 0.0  // 图片+视频组合进度
    @State private var livePhotoImageProgress: Double = 0.0  // 图片下载进度
    @State private var livePhotoVideoProgress: Double = 0.0  // 视频下载进度
    @State private var loadProgress: Double = 0.0
    @State private var loadSpeed: Double = 0.0 // 加载速率 (字节/秒)
    @State private var loadedBytes: Int64 = 0 // 已加载字节
    @State private var totalBytes: Int64 = 0 // 总字节数
    @State private var scale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    
    // 🔥 下载进度的本地镜像（用于触发 UI 更新）
    @State private var downloadProgress: Double = 0.0
    @State private var downloadSpeed: Double = 0.0
    @State private var downloadedBytes: Int64 = 0
    @State private var downloadTotalBytes: Int64 = 0
    @State private var downloadState: ResumableDownloadTask.DownloadState = .waiting  // 🔥 下载状态镜像
    
    // 🔥 断点续传下载任务
    @StateObject private var downloadManager = ResumableDownloadManager.shared
    @State private var downloadTask: ResumableDownloadTask?
    @State private var downloadCancellables = Set<AnyCancellable>()
    
    // 🔥 记录上次打印的进度（避免重复打印）
    @State private var lastPrintedProgress: Int = -1
    
    @State private var showSuccessAlert = false
    @State private var showDownloadOptions = false
    
    // 🔥 是否加载完成（用于显示保存按钮）
    @State private var isLoadingComplete = false
    
    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                
                // 主内容区域（不受下载进度影响）
                Group {
                if file.type == .video {
                    // 视频播放器（使用系统自带控件）
                    if let player = player {
                        VideoPlayer(player: player)
                            .ignoresSafeArea()
                            .id(videoURL) // 🔥 使用 videoURL 作为 id，而不是重新创建 player
                            .onAppear {
                                player.play() // 自动播放
                            }
                    } else if isLoading {
                        // 🔥 加载中显示黑色背景（不显示缩略图，避免视觉混乱）
                        Color.black
                            .ignoresSafeArea()
                    } else if let thumbnail = file.thumbnailImage {
                        thumbnail
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .blur(radius: 10)
                    }
                } else if file.type == .livePhoto {
                    // 🔥 Live Photo 显示
                    if let livePhoto = livePhoto {
                        LivePhotoView(livePhoto: livePhoto)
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
                            ProgressView("加载 Live Photo 中...")
                                .foregroundColor(.white)
                            
                            if livePhotoProgress > 0 {
                                VStack(spacing: 8) {
                                    ProgressView(value: livePhotoProgress, total: 1.0)
                                        .progressViewStyle(LinearProgressViewStyle(tint: .white))
                                        .frame(width: 200)
                                    
                                    Text("\(Int(livePhotoProgress * 100))%")
                                        .foregroundColor(.white)
                                        .font(.caption)
                                    
                                    // 🔥 显示详细信息（总大小、已下载、速率）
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
                
                // 🔥 进度覆盖层（统一显示加载和下载进度）
                // 条件：有 downloadTask 且状态为 downloading 或 paused，或者正在加载中
                if (downloadTask != nil && (downloadState == .downloading || downloadState == .paused)) || (isLoading && player == nil && file.type == .video) {
                    VStack {
                        Spacer()
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 12) {
                                // 🔥 根据状态显示不同的图标
                                if downloadState == .paused {
                                    Image(systemName: "pause.circle.fill")
                                        .foregroundColor(.yellow)
                                        .font(.title2)
                                } else {
                                    ProgressView()
                                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                                }
                                
                                VStack(alignment: .leading, spacing: 4) {
                                    // 🔥 根据状态显示不同的文字
                                    if downloadState == .paused {
                                        Text("已暂停")
                                            .foregroundColor(.yellow)
                                            .font(.subheadline)
                                    } else {
                                        Text(player == nil ? "加载中..." : "下载中...")
                                            .foregroundColor(.white)
                                            .font(.subheadline)
                                    }
                                    
                                    Text(file.name)
                                        .foregroundColor(.white.opacity(0.7))
                                        .font(.caption2)
                                        .lineLimit(1)
                                }
                                
                                Spacer()
                                
                                VStack(alignment: .trailing, spacing: 4) {
                                    // 🔥 使用本地 @State 变量（确保 UI 更新）
                                    if downloadTask != nil {
                                        Text("\(Int(downloadProgress * 100))%")
                                            .foregroundColor(.white)
                                            .font(.headline)
                                        
                                        // 🔥 根据状态显示暂停或继续按钮
                                        if downloadState == .paused {
                                            Button {
                                                resumeDownload()
                                            } label: {
                                                Image(systemName: "play.circle.fill")
                                                    .foregroundColor(.green)
                                                    .font(.title2)
                                            }
                                        } else if downloadState == .downloading {
                                            Button {
                                                pauseDownload()
                                            } label: {
                                                Image(systemName: "pause.circle.fill")
                                                    .foregroundColor(.white)
                                                    .font(.title2)
                                            }
                                        }
                                    } else {
                                        Text("\(Int(loadProgress * 100))%")
                                            .foregroundColor(.white)
                                            .font(.headline)
                                    }
                                }
                            }
                            
                            // 🔥 使用本地 @State 变量显示详细信息
                            if downloadTask != nil && downloadTotalBytes > 0 {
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
                            } else if totalBytes > 0 {
                                HStack {
                                    Text("\(formatBytes(loadedBytes)) / \(formatBytes(totalBytes))")
                                        .foregroundColor(.white.opacity(0.8))
                                        .font(.caption)
                                    
                                    Spacer()
                                    
                                    if loadSpeed > 0 {
                                        Text("\(formatSpeed(loadSpeed))")
                                            .foregroundColor(.white.opacity(0.8))
                                            .font(.caption)
                                    }
                                }
                            }
                        }
                        .padding()
                        .background(Color.black.opacity(0.85))
                        .cornerRadius(12)
                        .padding()
                    }
                } else if let task = downloadTask, 
                          case .paused = task.state {
                    // 暂停状态覆盖层
                    VStack {
                        Spacer()
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 12) {
                                Image(systemName: "pause.circle")
                                    .foregroundColor(.yellow)
                                    .font(.title)
                                
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("已暂停")
                                        .foregroundColor(.white)
                                        .font(.subheadline)
                                    
                                    Text(task.fileName)
                                        .foregroundColor(.white.opacity(0.7))
                                        .font(.caption2)
                                        .lineLimit(1)
                                }
                                
                                Spacer()
                                
                                VStack(alignment: .trailing, spacing: 4) {
                                    Text("\(Int(task.progress * 100))%")
                                        .foregroundColor(.yellow)
                                        .font(.headline)
                                    
                                    // 恢复按钮
                                    Button {
                                        resumeDownload()
                                    } label: {
                                        Image(systemName: "play.circle.fill")
                                            .foregroundColor(.green)
                                            .font(.title2)
                                    }
                                }
                            }
                            
                            // 显示已下载大小
                            if task.totalBytes > 0 {
                                Text("\(formatBytes(task.downloadedBytes)) / \(formatBytes(task.totalBytes))")
                                    .foregroundColor(.white.opacity(0.8))
                                    .font(.caption)
                            }
                        }
                        .padding()
                        .background(Color.black.opacity(0.85))
                        .cornerRadius(12)
                        .padding()
                    }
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
                    HStack(spacing: 16) {
                        // 🔥 加载中显示暂停按钮（使用本地状态镜像）
                        if downloadTask != nil && !isLoadingComplete {
                            if case .downloading = downloadState {
                                Button {
                                    pauseDownload()
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "pause.circle.fill")
                                        Text("暂停")
                                    }
                                }
                                .foregroundColor(.yellow)
                            } else if case .paused = downloadState {
                                Button {
                                    resumeDownload()
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "play.circle.fill")
                                        Text("继续")
                                    }
                                }
                                .foregroundColor(.green)
                            }
                        }
                        
                        // 🔥 加载完成后显示"保存"按钮
                        if isLoadingComplete {
                            Button {
                                saveToPhotos()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "square.and.arrow.down")
                                    Text("保存")
                                }
                            }
                            .foregroundColor(.white)
                        }
                    }
                }
            }
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black.opacity(0.8), for: .navigationBar)
        }
        .task {
            print("🎬 .task 开始执行（View 出现）")
            print("   file.name: \(file.name)")
            print("   file.type: \(file.type)")
            
            switch file.type {
            case .video:
                print("📹 准备加载视频")
                await loadVideo()
            case .livePhoto:
                print("🌟 准备加载 Live Photo")
                await loadLivePhoto()
            case .image, .folder:
                print("🖼️ 准备加载图片")
                await loadFullImage()
            }
            
            print("✅ .task 执行完成")
        }
        .onDisappear {
            print("🔹 onDisappear 触发")
            
            // 🔥 重要：清理临时视频文件
            cleanupTempVideo()
            
            // 🔥 清理 Live Photo 临时文件
            cleanupLivePhotoTempFiles()
            
            // 🔥 处理下载任务：暂停并保留进度
            if let task = downloadTask {
                if !isLoadingComplete {
                    // 加载未完成，暂停任务
                    print("🔹 关闭预览，暂停加载任务: \(task.fileName)")
                    pauseDownload()
                }
                // 从 activeTasks 中移除，但保留临时文件和任务信息
                downloadManager.cleanupTaskFromMemory(task: task)
                downloadTask = nil
            }
            
            // 🔥 清理订阅
            downloadCancellables.removeAll()
        }
        .alert("保存成功", isPresented: $showSuccessAlert) {
            Button("好的", role: .cancel) { }
        } message: {
            Text(saveSuccessMessage)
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
                isLoadingComplete = true  // 🔥 图片加载完成
            }
        } catch {
            print("加载原图失败: \(error)")
        }
    }
    
    // 🔥 加载 Live Photo（同时下载图片和视频，合成 PHLivePhoto）
    private func loadLivePhoto() async {
        print("🔹 loadLivePhoto() 开始")
        isLoading = true
        livePhotoProgress = 0.0
        defer { 
            if livePhoto == nil {
                isLoading = false 
            }
        }
        
        guard let root = viewModel.currentRoot else {
            print("❌ currentRoot 为 nil")
            return
        }
        
        // 缓存 key
        let cacheKey = "\(root.id)_\(file.id)_livephoto"
        
        // 🔥 先检查缓存
        if let cached = viewModel.cacheManager.getLivePhoto(for: cacheKey) {
            print("✅ 从缓存加载 Live Photo")
            await createLivePhotoFromData(imageData: cached.imageData, videoData: cached.videoData)
            return
        }
        
        // 获取图片和视频的下载 URL
        let baseURL = viewModel.serverBaseURL
        guard let imageUrl = file.fullUrl,
              let videoUrl = file.videoUrl else {
            print("❌ Live Photo 缺少图片或视频 URL")
            return
        }
        
        let imageURLString = "\(baseURL)\(imageUrl)"
        let videoURLString = "\(baseURL)\(videoUrl)"
        
        print("   图片 URL: \(imageURLString)")
        print("   视频 URL: \(videoURLString)")
        
        // 计算总大小（用于显示）
        let totalSize = file.fileSize ?? 0
        await MainActor.run {
            self.totalBytes = totalSize
        }
        
        // 重置进度
        await MainActor.run {
            livePhotoImageProgress = 0.0
            livePhotoVideoProgress = 0.0
            livePhotoProgress = 0.0
            loadedBytes = 0
            loadSpeed = 0.0
        }
        
        do {
            // 并行下载图片和视频，使用独立的进度追踪
            async let imageDataTask = downloadLivePhotoComponent(from: imageURLString, isImage: true)
            async let videoDataTask = downloadLivePhotoComponent(from: videoURLString, isImage: false)
            
            let (imageData, videoData) = try await (imageDataTask, videoDataTask)
            
            print("✅ 图片下载完成: \(imageData.count) bytes")
            print("✅ 视频下载完成: \(videoData.count) bytes")
            
            // 🔥 保存到缓存
            viewModel.cacheManager.cacheLivePhoto(imageData: imageData, videoData: videoData, for: cacheKey)
            
            // 保存到临时文件
            let tempDir = FileManager.default.temporaryDirectory
            let imageFileName = file.imageFileName ?? "live_photo.heic"
            let videoFileName = file.videoFileName ?? "live_photo.mov"
            
            let imageTempURL = tempDir.appendingPathComponent(UUID().uuidString + "_" + imageFileName)
            let videoTempURL = tempDir.appendingPathComponent(UUID().uuidString + "_" + videoFileName)
            
            try imageData.write(to: imageTempURL)
            try videoData.write(to: videoTempURL)
            
            print("✅ 临时文件保存成功")
            print("   图片: \(imageTempURL.path)")
            print("   视频: \(videoTempURL.path)")
            
            // 保存 URL 用于后续保存到相册
            self.livePhotoImageURL = imageTempURL
            self.livePhotoVideoURL = videoTempURL
            
            // 合成 PHLivePhoto
            await MainActor.run {
                livePhotoProgress = 0.95
            }
            
            // 使用 PHLivePhoto.request 来创建 Live Photo
            let createdLivePhoto = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<PHLivePhoto, Error>) in
                PHLivePhoto.request(
                    withResourceFileURLs: [imageTempURL, videoTempURL],
                    placeholderImage: UIImage(data: imageData),
                    targetSize: .zero,
                    contentMode: .aspectFit
                ) { livePhoto, info in
                    if let error = info[PHLivePhotoInfoErrorKey] as? Error {
                        continuation.resume(throwing: error)
                    } else if let livePhoto = livePhoto {
                        // 检查是否是降级的占位图
                        let isDegraded = (info[PHLivePhotoInfoIsDegradedKey] as? Bool) ?? false
                        if !isDegraded {
                            continuation.resume(returning: livePhoto)
                        }
                        // 如果是降级版本，等待最终版本
                    } else {
                        continuation.resume(throwing: NSError(domain: "LivePhoto", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法创建 Live Photo"]))
                    }
                }
            }
            
            await MainActor.run {
                self.livePhoto = createdLivePhoto
                self.livePhotoProgress = 1.0
                self.isLoading = false
                self.isLoadingComplete = true
                print("✅ Live Photo 加载完成")
            }
            
        } catch {
            print("❌ 加载 Live Photo 失败: \(error)")
            await MainActor.run {
                isLoading = false
            }
        }
    }
    
    // 🔥 从缓存数据创建 Live Photo
    private func createLivePhotoFromData(imageData: Data, videoData: Data) async {
        let tempDir = FileManager.default.temporaryDirectory
        let imageFileName = file.imageFileName ?? "live_photo.heic"
        let videoFileName = file.videoFileName ?? "live_photo.mov"
        
        let imageTempURL = tempDir.appendingPathComponent(UUID().uuidString + "_" + imageFileName)
        let videoTempURL = tempDir.appendingPathComponent(UUID().uuidString + "_" + videoFileName)
        
        do {
            try imageData.write(to: imageTempURL)
            try videoData.write(to: videoTempURL)
            
            self.livePhotoImageURL = imageTempURL
            self.livePhotoVideoURL = videoTempURL
            
            let createdLivePhoto = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<PHLivePhoto, Error>) in
                PHLivePhoto.request(
                    withResourceFileURLs: [imageTempURL, videoTempURL],
                    placeholderImage: UIImage(data: imageData),
                    targetSize: .zero,
                    contentMode: .aspectFit
                ) { livePhoto, info in
                    if let error = info[PHLivePhotoInfoErrorKey] as? Error {
                        continuation.resume(throwing: error)
                    } else if let livePhoto = livePhoto {
                        let isDegraded = (info[PHLivePhotoInfoIsDegradedKey] as? Bool) ?? false
                        if !isDegraded {
                            continuation.resume(returning: livePhoto)
                        }
                    } else {
                        continuation.resume(throwing: NSError(domain: "LivePhoto", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法创建 Live Photo"]))
                    }
                }
            }
            
            await MainActor.run {
                self.livePhoto = createdLivePhoto
                self.livePhotoProgress = 1.0
                self.isLoading = false
                self.isLoadingComplete = true
                print("✅ Live Photo 从缓存加载完成")
            }
        } catch {
            print("❌ 从缓存创建 Live Photo 失败: \(error)")
            await MainActor.run {
                isLoading = false
            }
        }
    }
    
    // 🔥 下载 Live Photo 组件（图片或视频）- 使用高效的 URLSession download
    private func downloadLivePhotoComponent(from urlString: String, isImage: Bool) async throws -> Data {
        guard let url = URL(string: urlString) else {
            throw URLError(.badURL)
        }
        
        // 🔥 使用 URLSession downloadTask 实现高效下载
        // 注意：struct 中不能使用 [weak self]
        let updateProgress: (Double, Double, Bool) -> Void = { progress, speed, isImageComponent in
            Task { @MainActor in
                if isImageComponent {
                    self.livePhotoImageProgress = progress
                } else {
                    self.livePhotoVideoProgress = progress
                }
                self.livePhotoProgress = (self.livePhotoImageProgress + self.livePhotoVideoProgress) / 2.0
                let totalReceived = Int64(Double(self.totalBytes) * self.livePhotoProgress)
                self.loadedBytes = totalReceived
                self.loadSpeed = speed
            }
        }
        
        return try await withCheckedThrowingContinuation { continuation in
            let delegate = LivePhotoDownloadDelegate(
                isImage: isImage,
                onProgress: { progress, speed in
                    updateProgress(progress, speed, isImage)
                },
                onComplete: { result in
                    switch result {
                    case .success(let data):
                        continuation.resume(returning: data)
                    case .failure(let error):
                        continuation.resume(throwing: error)
                    }
                }
            )
            
            let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
            let task = session.downloadTask(with: url)
            task.resume()
        }
    }
    
    private func loadVideo() async {
        print("🔹 loadVideo() 开始 - 预览模式")
        print("   当前 downloadTask: \(downloadTask != nil ? "存在" : "nil")")
        print("   当前 player: \(player != nil ? "存在" : "nil")")
        
        // 🔥 设置加载状态（预览模式，不自动保存到相册）
        await MainActor.run {
            isLoading = true
            loadProgress = 0.0
            loadedBytes = 0
            totalBytes = 0
            loadSpeed = 0.0
        }
        
        defer {
            Task { @MainActor in
                if self.player == nil {
                    self.isLoading = false
                }
            }
        }
        
        guard let root = viewModel.currentRoot else { 
            print("❌ currentRoot 为 nil")
            return 
        }
        
        // 1. 只检查缓存（不下载）
        let cacheKey = "\(root.id)_\(file.id)_full"
        if let cachedData = checkCacheOnly(cacheKey: cacheKey) {
            print("✅ 从缓存加载视频: \(file.name)")
            // 🔥 文件已有完整缓存，清理可能存在的旧下载任务
            downloadManager.cleanupTaskCompletely(rootId: root.id, fileId: file.id)
            await createPlayerWithData(cachedData)
            return
        }
        
        // 2. 没有缓存，启动断点续传下载（显示进度）
        print("🔄 缓存未命中，启动断点续传下载: \(file.name)")
        await MainActor.run {
            startResumableDownload()
        }
    }
    
    /// 只检查缓存（不下载）
    private func checkCacheOnly(cacheKey: String) -> Data? {
        // 只检查 ServerMediaCache，不触发网络请求
        return viewModel.cacheManager.getFullImage(for: cacheKey)
    }
    
    /// 从缓存加载视频（下载完成后调用）
    private func loadFromCache() async {
        guard let root = viewModel.currentRoot else { return }
        let cacheKey = "\(root.id)_\(file.id)_full"
        
        // 下载完成后，缓存应该已存在
        if let cachedData = checkCacheOnly(cacheKey: cacheKey) {
            await createPlayerWithData(cachedData)
        } else {
            print("⚠️ 下载完成但缓存中没有数据")
        }
    }
    
    /// 使用数据创建播放器
    private func createPlayerWithData(_ data: Data) async {
        do {
            // 写入临时文件（AVPlayer 需要文件 URL）
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(file.name.components(separatedBy: ".").last ?? "mp4")
            
            try data.write(to: tempURL)
            
            await MainActor.run {
                self.videoURL = tempURL
                if self.player == nil {
                    self.player = AVPlayer(url: tempURL)
                    print("✅ 创建视频播放器: \(file.name)")
                }
                self.isLoading = false
                self.loadProgress = 1.0
                self.isLoadingComplete = true  // 🔥 视频加载完成
            }
        } catch {
            print("❌ 创建播放器失败: \(error)")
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
    
    // 🔥 清理 Live Photo 临时文件
    private func cleanupLivePhotoTempFiles() {
        if let imageURL = livePhotoImageURL {
            try? FileManager.default.removeItem(at: imageURL)
            print("🧹 清理 Live Photo 图片临时文件: \(imageURL.lastPathComponent)")
        }
        if let videoURL = livePhotoVideoURL {
            try? FileManager.default.removeItem(at: videoURL)
            print("🧹 清理 Live Photo 视频临时文件: \(videoURL.lastPathComponent)")
        }
        livePhotoImageURL = nil
        livePhotoVideoURL = nil
        livePhoto = nil
    }
    
    // 🔥 保存成功消息
    private var saveSuccessMessage: String {
        switch file.type {
        case .video:
            return "视频已保存到相册"
        case .livePhoto:
            return "Live Photo 已保存到相册"
        case .image, .folder:
            return "图片已保存到相册"
        }
    }
    
    // MARK: - 断点续传下载方法
    
    /// 开始断点续传下载
    private func startResumableDownload() {
        print("🔹 startResumableDownload() 调用")
        print("   当前 downloadTask: \(downloadTask != nil ? "存在" : "nil")")
        
        guard let root = viewModel.currentRoot else {
            print("❌ currentRoot 为 nil")
            return
        }
        
        // 如果已经有任务了，检查是否需要更新下载意图
        if let existingTask = downloadTask {
            print("⚠️ 本地已有 downloadTask，状态: \(existingTask.state)")
            
            if case .paused = existingTask.state {
                resumeDownload()
            }
            return
        } else {
            print("✅ 本地 downloadTask 为 nil，准备创建新任务")
        }
        
        // 🔥 重置本地进度变量
        downloadProgress = 0.0
        downloadSpeed = 0.0
        downloadedBytes = 0
        downloadTotalBytes = 0
        lastPrintedProgress = -1  // 重置打印状态
        
        // 获取服务器 URL
        let baseURL = "http://\(viewModel.mediaService.serverIP):\(viewModel.mediaService.serverPort)"
        print("🔹 服务器 URL: \(baseURL)")
        
        // 创建或获取下载任务
        let task = downloadManager.startDownload(
            rootId: root.id,
            fileId: file.id,
            fileName: file.name,
            baseURL: baseURL
        )
        
        print("🔹 下载任务已创建，状态: \(task.state)")
        self.downloadTask = task
        
        // 订阅任务状态变化
        setupDownloadObservers(task: task)
        
        print("✅ startResumableDownload() 完成，downloadTask: \(self.downloadTask != nil)")
    }
    
    /// 暂停下载
    private func pauseDownload() {
        guard let task = downloadTask else { return }
        downloadManager.pauseDownload(task: task)
    }
    
    /// 恢复下载
    private func resumeDownload() {
        guard let task = downloadTask else { return }
        downloadManager.resumeDownload(task: task)
    }
    
    /// 取消下载
    private func cancelDownload() {
        guard let task = downloadTask else { return }
        downloadManager.cancelDownload(task: task)
        downloadTask = nil
    }
    
    /// 设置下载任务观察者
    private func setupDownloadObservers(task: ResumableDownloadTask) {
        print("🔹 setupDownloadObservers() - 开始订阅任务状态")
        
        // 清除之前的订阅
        downloadCancellables.removeAll()
        
        // 🔥 立即从任务中读取当前进度（恢复的任务可能已有进度）
        downloadProgress = task.progress
        downloadedBytes = task.downloadedBytes
        downloadTotalBytes = task.totalBytes
        downloadSpeed = task.speed
        lastPrintedProgress = (Int(downloadProgress * 100) / 10) * 10  // 设置已打印的里程碑
        print("🔄 初始化本地进度: \(Int(downloadProgress * 100))%, \(downloadedBytes)/\(downloadTotalBytes) bytes")
        
        // 🔥 监听下载进度（更新本地 @State 以触发 UI 刷新）
        task.$progress
            .receive(on: DispatchQueue.main)
            .sink { [self] progress in
                self.downloadProgress = progress
                // 只在关键点打印（每10%且不重复）
                let percentage = Int(progress * 100)
                let progressMilestone = (percentage / 10) * 10  // 0, 10, 20, ...
                if progressMilestone != self.lastPrintedProgress && (percentage >= progressMilestone) {
                    print("📊 下载进度: \(progressMilestone)%")
                    self.lastPrintedProgress = progressMilestone
                }
            }
            .store(in: &downloadCancellables)
        
        // 🔥 监听下载字节数
        task.$downloadedBytes
            .receive(on: DispatchQueue.main)
            .sink { [self] bytes in
                self.downloadedBytes = bytes
            }
            .store(in: &downloadCancellables)
        
        // 🔥 监听总字节数
        task.$totalBytes
            .receive(on: DispatchQueue.main)
            .sink { [self] bytes in
                self.downloadTotalBytes = bytes
            }
            .store(in: &downloadCancellables)
        
        // 🔥 监听下载速度
        task.$speed
            .receive(on: DispatchQueue.main)
            .sink { [self] speed in
                self.downloadSpeed = speed
            }
            .store(in: &downloadCancellables)
        
        // 监听下载状态
        task.$state
            .receive(on: DispatchQueue.main)
            .sink { state in
                print("📡 下载状态变化: \(state)")
                
                // 🔥 更新本地状态镜像（触发 UI 更新）
                self.downloadState = state
                
                if case .completed = state {
                    // 🔥 下载完成，保存到缓存
                    if let data = task.downloadedData,
                       let root = self.viewModel.currentRoot {
                        let cacheKey = "\(root.id)_\(self.file.id)_full"
                        self.viewModel.cacheManager.cacheFullImage(data, for: cacheKey)
                        print("✅ 下载的数据已保存到缓存")
                    }
                    
                    // 🔥 下载完成，关闭加载状态
                    Task { @MainActor in
                        self.isLoading = false
                        self.isLoadingComplete = true  // 🔥 设置加载完成
                    }
                    
                    // 🔥 下载完成，创建播放器（如果是视频预览）
                    if self.file.type == .video && self.player == nil {
                        Task {
                            await self.loadFromCache()
                        }
                    }
                    
                    print("ℹ️ 加载完成，用户可点击保存按钮保存到相册")
                } else if case .failed(let error) = state {
                    print("❌ 下载失败: \(error.localizedDescription)")
                    Task { @MainActor in
                        self.isLoading = false
                    }
                }
            }
            .store(in: &downloadCancellables)
        
        print("✅ 订阅完成，cancellables数量: \(downloadCancellables.count)")
    }
    
    /// 🔥 保存到相册（简化版）
    private func saveToPhotos() {
        Task {
            if file.type == .livePhoto {
                // 🔥 Live Photo 需要同时保存图片和视频
                guard let imageURL = livePhotoImageURL,
                      let videoURL = livePhotoVideoURL else {
                    print("❌ Live Photo 临时文件不存在")
                    return
                }
                
                await viewModel.saveLivePhotoToPhotoLibrary(imageURL: imageURL, videoURL: videoURL)
                
                if viewModel.errorMessage == nil {
                    await MainActor.run {
                        showSuccessAlert = true
                    }
                }
            } else {
                // 图片或视频
                if let cachedData = try? await viewModel.loadFullImage(file: file) {
                    await viewModel.saveToPhotoLibraryDirect(
                        data: cachedData,
                        fileName: file.name,
                        fileType: file.type
                    )
                    
                    if viewModel.errorMessage == nil {
                        await MainActor.run {
                            showSuccessAlert = true
                        }
                    }
                }
            }
        }
    }
    
    /// 保存已完成的下载到相册（旧方法，保留兼容）
    private func saveCompletedDownload() {
        saveToPhotos()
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

// 🔥 Live Photo 高效下载代理
private class LivePhotoDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    let isImage: Bool
    let onProgress: (Double, Double) -> Void  // (progress, speed)
    let onComplete: (Result<Data, Error>) -> Void
    
    private var lastUpdateTime: Date?
    private var lastBytes: Int64 = 0
    
    init(isImage: Bool, onProgress: @escaping (Double, Double) -> Void, onComplete: @escaping (Result<Data, Error>) -> Void) {
        self.isImage = isImage
        self.onProgress = onProgress
        self.onComplete = onComplete
    }
    
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            let data = try Data(contentsOf: location)
            onProgress(1.0, 0)
            onComplete(.success(data))
        } catch {
            onComplete(.failure(error))
        }
        session.invalidateAndCancel()
    }
    
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let now = Date()
        
        if lastUpdateTime == nil {
            lastUpdateTime = now
        }
        
        // 每 100ms 更新一次进度
        if let lastUpdate = lastUpdateTime, now.timeIntervalSince(lastUpdate) >= 0.1 {
            let progress = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
            
            // 计算速率
            let bytesThisInterval = totalBytesWritten - lastBytes
            let timeInterval = now.timeIntervalSince(lastUpdate)
            let speed = timeInterval > 0 ? Double(bytesThisInterval) / timeInterval : 0
            
            lastUpdateTime = now
            lastBytes = totalBytesWritten
            
            onProgress(progress, speed)
        }
    }
    
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            onComplete(.failure(error))
        }
        session.invalidateAndCancel()
    }
}

