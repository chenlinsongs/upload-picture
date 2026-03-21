import SwiftUI
import AVKit
import Combine
import Photos
import PhotosUI

/// 媒体预览容器视图 - 支持左右滑动切换图片/视频
struct MediaPreviewContainerView: View {
    @ObservedObject var viewModel: ServerBrowserViewModel
    @Environment(\.dismiss) var dismiss
    
    /// 当前选中的文件索引
    @State private var currentIndex: Int
    
    /// 文件列表（只包含媒体文件，不含文件夹）
    let files: [FileSystemItem]
    
    /// 保存成功提示
    @State private var showSaveSuccess = false
    
    /// 🔥 每个页面的加载状态（使用文件 ID 作为 key）
    @State private var pageLoadingStates: [String: Bool] = [:]
    
    /// 🔥 当前 Live Photo 的临时文件 URL（由子视图回调设置）
    @State private var currentLivePhotoImageURL: URL?
    @State private var currentLivePhotoVideoURL: URL?
    
    /// 当前页面是否正在加载
    private var isCurrentPageLoading: Bool {
        guard let file = currentFile else { return true }
        return pageLoadingStates[file.id] ?? true
    }
    
    init(viewModel: ServerBrowserViewModel, files: [FileSystemItem], initialIndex: Int) {
        self.viewModel = viewModel
        self.files = files
        self._currentIndex = State(initialValue: initialIndex)
    }
    
    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                
                // 使用 TabView 实现滑动切换
                TabView(selection: $currentIndex) {
                    ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                        MediaPreviewPage(
                            file: file,
                            viewModel: viewModel,
                            onLoadingStateChanged: { isLoading in
                                // 🔥 每个页面报告自己的加载状态
                                pageLoadingStates[file.id] = isLoading
                            },
                            onLivePhotoReady: { imageURL, videoURL in
                                // 🔥 当 Live Photo 加载完成时，保存临时文件 URL
                                if file.id == currentFile?.id {
                                    currentLivePhotoImageURL = imageURL
                                    currentLivePhotoVideoURL = videoURL
                                }
                            }
                        )
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never)) // 隐藏系统的页面指示器
                .ignoresSafeArea()
                
                // 🔥 底部图片索引指示器（仅在加载完成后显示）
                if !isCurrentPageLoading {
                    VStack {
                        Spacer()
                        Text("\(currentIndex + 1) / \(files.count)")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.6))
                            .clipShape(Capsule())
                            .padding(.bottom, 30)
                    }
                    .transition(.opacity)
                }
            }
            .navigationTitle(currentFile?.name ?? "预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") {
                        dismiss()
                    }
                    .foregroundColor(.white)
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    // 🔥 优化保存按钮样式 - 只有一个圆形背景
                    Button {
                        saveCurrentFile()
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(size: 18))
                            .foregroundColor(.white)
                    }
                }
            }
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black.opacity(0.8), for: .navigationBar)
        }
        .alert("保存成功", isPresented: $showSaveSuccess) {
            Button("好的", role: .cancel) { }
        } message: {
            if let file = currentFile {
                switch file.type {
                case .video:
                    Text("视频已保存到相册")
                case .livePhoto:
                    Text("Live Photo 已保存到相册")
                case .image, .folder:
                    Text("图片已保存到相册")
                }
            }
        }
    }
    
    /// 当前显示的文件
    private var currentFile: FileSystemItem? {
        guard currentIndex >= 0 && currentIndex < files.count else { return nil }
        return files[currentIndex]
    }
    
    /// 保存当前文件到相册
    private func saveCurrentFile() {
        guard let file = currentFile else { return }
        
        Task {
            if file.type == .livePhoto {
                // 🔥 Live Photo 使用已加载的临时文件保存
                guard let imageURL = currentLivePhotoImageURL,
                      let videoURL = currentLivePhotoVideoURL else {
                    print("❌ Live Photo 尚未加载完成，无法保存")
                    return
                }
                
                await viewModel.saveLivePhotoToPhotoLibrary(imageURL: imageURL, videoURL: videoURL)
                
                if viewModel.errorMessage == nil {
                    await MainActor.run {
                        showSaveSuccess = true
                    }
                }
            } else {
                // 图片或视频
                do {
                    let data = try await viewModel.loadFullImage(file: file)
                    await viewModel.saveToPhotoLibraryDirect(
                        data: data,
                        fileName: file.name,
                        fileType: file.type
                    )
                    
                    if viewModel.errorMessage == nil {
                        await MainActor.run {
                            showSaveSuccess = true
                        }
                    }
                } catch {
                    print("❌ 保存失败: \(error)")
                }
            }
        }
    }
}

/// 单个媒体预览页面 - 封装 ImageDetailView 的核心内容
struct MediaPreviewPage: View {
    let file: FileSystemItem
    @ObservedObject var viewModel: ServerBrowserViewModel
    
    /// 🔥 向外报告加载状态的回调
    var onLoadingStateChanged: ((Bool) -> Void)?
    
    /// 🔥 Live Photo 加载完成回调（传递图片URL和视频URL）
    var onLivePhotoReady: ((URL, URL) -> Void)?
    
    @State private var fullImage: Image?
    @State private var videoURL: URL?
    @State private var player: AVPlayer?
    @State private var isLoadingInternal = false
    @State private var loadProgress: Double = 0.0
    @State private var loadSpeed: Double = 0.0
    @State private var loadedBytes: Int64 = 0
    @State private var totalBytes: Int64 = 0
    @State private var scale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    
    // 下载相关状态
    @State private var downloadProgress: Double = 0.0
    @State private var downloadSpeed: Double = 0.0
    @State private var downloadedBytes: Int64 = 0
    @State private var downloadTotalBytes: Int64 = 0
    @State private var downloadState: ResumableDownloadTask.DownloadState = .waiting
    
    @StateObject private var downloadManager = ResumableDownloadManager.shared
    @State private var downloadTask: ResumableDownloadTask?
    @State private var downloadCancellables = Set<AnyCancellable>()
    @State private var lastPrintedProgress: Int = -1
    
    @State private var showSuccessAlert = false
    @State private var isLoadingComplete = false
    
    /// 当前加载操作的唯一 ID，用于过滤旧的进度回调
    @State private var currentLoadID: UUID?
    
    // 🔥 Live Photo 相关状态
    @State private var livePhoto: PHLivePhoto?
    @State private var livePhotoImageURL: URL?
    @State private var livePhotoVideoURL: URL?
    @State private var livePhotoProgress: Double = 0.0
    @State private var livePhotoImageProgress: Double = 0.0
    @State private var livePhotoVideoProgress: Double = 0.0
    
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            
            // 主内容区域
            Group {
                switch file.type {
                case .video:
                    videoContent
                case .livePhoto:
                    livePhotoContent
                case .image, .folder:
                    imageContent
                }
            }
            
            // 进度覆盖层
            progressOverlay
        }
        .task {
            switch file.type {
            case .video:
                await loadVideo()
            case .livePhoto:
                await loadLivePhoto()
            case .image, .folder:
                await loadFullImage()
            }
        }
        .onAppear {
            // 🔥 页面出现时，同步当前加载状态到外部
            // 如果已加载完成，立即更新；如果还在加载，保持 true
            onLoadingStateChanged?(!isLoadingComplete)
        }
        .onDisappear {
            cleanupResources()
        }
        .alert("保存成功", isPresented: $showSuccessAlert) {
            Button("好的", role: .cancel) { }
        } message: {
            switch file.type {
            case .video:
                Text("视频已保存到相册")
            case .livePhoto:
                Text("Live Photo 已保存到相册")
            case .image, .folder:
                Text("图片已保存到相册")
            }
        }
    }
    
    // MARK: - 视频内容
    
    @ViewBuilder
    private var videoContent: some View {
        if let player = player {
            VideoPlayer(player: player)
                .ignoresSafeArea()
                .id(videoURL)
                .onAppear {
                    player.play()
                }
        } else if isLoadingInternal {
            Color.black.ignoresSafeArea()
        } else if let thumbnail = file.thumbnailImage {
            thumbnail
                .resizable()
                .aspectRatio(contentMode: .fit)
                .blur(radius: 10)
        }
    }
    
    // MARK: - 图片内容
    
    @ViewBuilder
    private var imageContent: some View {
        if let image = fullImage {
            // 🔥 根据缩放状态选择不同的手势配置
            if scale > 1.0 {
                // 放大状态：支持拖动和缩放
                zoomableImageView(image: image)
            } else {
                // 正常状态：只支持缩放和双击，让 TabView 滑动正常工作
                normalImageView(image: image)
            }
        } else if isLoadingInternal {
            VStack(spacing: 20) {
                ProgressView("加载图片中...")
                    .foregroundColor(.white)
                
                if loadProgress > 0 {
                    VStack(spacing: 8) {
                        ProgressView(value: loadProgress, total: 1.0)
                            .progressViewStyle(LinearProgressViewStyle(tint: .white))
                            .frame(width: 200)
                        
                        Text("\(Int(loadProgress * 100))%")
                            .foregroundColor(.white)
                            .font(.caption)
                        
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
    
    // MARK: - Live Photo 内容
    
    @ViewBuilder
    private var livePhotoContent: some View {
        if let livePhoto = livePhoto {
            // 🔥 根据缩放状态选择不同的手势配置，与图片保持一致
            if scale > 1.0 {
                // 放大状态：支持拖动和缩放
                zoomableLivePhotoView(livePhoto: livePhoto)
            } else {
                // 正常状态：只支持缩放和双击，让 TabView 滑动正常工作
                normalLivePhotoView(livePhoto: livePhoto)
            }
        } else if isLoadingInternal {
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
    }
    
    // MARK: - 图片视图辅助函数
    
    /// 正常状态的 Live Photo 视图 - 不拦截水平滑动
    @ViewBuilder
    private func normalLivePhotoView(livePhoto: PHLivePhoto) -> some View {
        LivePhotoView(livePhoto: livePhoto)
            .scaleEffect(scale)
            .offset(offset)
            // 🔥 使用 simultaneousGesture 让缩放手势不阻止 TabView 滑动
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { value in
                        scale = value
                    }
                    .onEnded { _ in
                        withAnimation {
                            if scale < 1.0 {
                                scale = 1.0
                            }
                        }
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation {
                    scale = 2.0
                }
            }
    }
    
    /// 放大状态的 Live Photo 视图 - 支持拖动平移
    @ViewBuilder
    private func zoomableLivePhotoView(livePhoto: PHLivePhoto) -> some View {
        LivePhotoView(livePhoto: livePhoto)
            .scaleEffect(scale)
            .offset(offset)
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        scale = value
                    }
                    .onEnded { _ in
                        withAnimation {
                            if scale < 1.0 {
                                scale = 1.0
                                offset = .zero
                            }
                        }
                    }
            )
            .gesture(
                DragGesture()
                    .onChanged { value in
                        offset = value.translation
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation {
                    scale = 1.0
                    offset = .zero
                }
            }
    }
    
    /// 正常状态的图片视图 - 不拦截水平滑动
    @ViewBuilder
    private func normalImageView(image: Image) -> some View {
        image
            .resizable()
            .aspectRatio(contentMode: .fit)
            .scaleEffect(scale)
            .offset(offset)
            // 🔥 使用 simultaneousGesture 让缩放手势不阻止 TabView 滑动
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { value in
                        scale = value
                    }
                    .onEnded { _ in
                        withAnimation {
                            if scale < 1.0 {
                                scale = 1.0
                            }
                        }
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation {
                    scale = 2.0
                }
            }
    }
    
    /// 放大状态的图片视图 - 支持拖动平移
    @ViewBuilder
    private func zoomableImageView(image: Image) -> some View {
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
                    .onEnded { _ in
                        withAnimation {
                            if scale < 1.0 {
                                scale = 1.0
                                offset = .zero
                            }
                        }
                    }
            )
            .gesture(
                DragGesture()
                    .onChanged { value in
                        offset = value.translation
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation {
                    scale = 1.0
                    offset = .zero
                }
            }
    }
    
    // MARK: - 进度覆盖层
    
    @ViewBuilder
    private var progressOverlay: some View {
        if (downloadTask != nil && (downloadState == .downloading || downloadState == .paused)) || (isLoadingInternal && player == nil && file.type == .video) {
            VStack {
                Spacer()
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        if downloadState == .paused {
                            Image(systemName: "pause.circle.fill")
                                .foregroundColor(.yellow)
                                .font(.title2)
                        } else {
                            ProgressView()
                                .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        }
                        
                        VStack(alignment: .leading, spacing: 4) {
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
                            if downloadTask != nil {
                                Text("\(Int(downloadProgress * 100))%")
                                    .foregroundColor(.white)
                                    .font(.headline)
                                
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
        }
    }
    
    // MARK: - 加载方法
    
    private func loadFullImage() async {
        if fullImage != nil { return }
        if isLoadingInternal { return }
        
        let loadID = UUID()
        currentLoadID = loadID
        
        isLoadingInternal = true
        onLoadingStateChanged?(true)
        loadProgress = 0.0
        loadedBytes = 0
        totalBytes = 0
        loadSpeed = 0.0
        defer { 
            if currentLoadID == loadID {
                isLoadingInternal = false
                onLoadingStateChanged?(false)
            }
        }
        
        do {
            let data = try await viewModel.loadFullImage(
                file: file,
                progressHandler: { progress in
                    guard self.currentLoadID == loadID else { return }
                    self.loadProgress = progress
                },
                detailHandler: { loaded, total, speed in
                    guard self.currentLoadID == loadID else { return }
                    self.loadedBytes = loaded
                    self.totalBytes = total
                    self.loadSpeed = speed
                }
            )
            
            guard currentLoadID == loadID else { return }
            
            if let uiImage = UIImage(data: data) {
                fullImage = Image(uiImage: uiImage)
                isLoadingComplete = true
            }
        } catch {
            print("加载原图失败: \(error)")
        }
    }
    
    // 🔥 加载 Live Photo（同时下载图片和视频，合成 PHLivePhoto）
    private func loadLivePhoto() async {
        if livePhoto != nil { return }
        if isLoadingInternal { return }
        
        let loadID = UUID()
        currentLoadID = loadID
        
        print("🔹 loadLivePhoto() 开始 [MediaPreviewPage]")
        isLoadingInternal = true
        onLoadingStateChanged?(true)
        livePhotoProgress = 0.0
        defer { 
            if livePhoto == nil && currentLoadID == loadID {
                isLoadingInternal = false
                onLoadingStateChanged?(false)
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
            print("✅ 从缓存加载 Live Photo [MediaPreviewPage]")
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
        
        // 计算总大小
        let totalFileSize = file.fileSize ?? 0
        await MainActor.run {
            self.totalBytes = totalFileSize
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
            
            // 保存 URL 用于后续保存到相册
            self.livePhotoImageURL = imageTempURL
            self.livePhotoVideoURL = videoTempURL
            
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
                self.isLoadingInternal = false
                self.isLoadingComplete = true
                self.onLoadingStateChanged?(false)
                
                // 🔥 通知父视图 Live Photo 已准备好保存
                if let imageURL = self.livePhotoImageURL, let videoURL = self.livePhotoVideoURL {
                    self.onLivePhotoReady?(imageURL, videoURL)
                }
                print("✅ Live Photo 加载完成")
            }
            
        } catch {
            print("❌ 加载 Live Photo 失败: \(error)")
            await MainActor.run {
                isLoadingInternal = false
                onLoadingStateChanged?(false)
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
                self.isLoadingInternal = false
                self.isLoadingComplete = true
                self.onLoadingStateChanged?(false)
                
                if let imageURL = self.livePhotoImageURL, let videoURL = self.livePhotoVideoURL {
                    self.onLivePhotoReady?(imageURL, videoURL)
                }
                print("✅ Live Photo 从缓存加载完成 [MediaPreviewPage]")
            }
        } catch {
            print("❌ 从缓存创建 Live Photo 失败: \(error)")
            await MainActor.run {
                isLoadingInternal = false
                onLoadingStateChanged?(false)
            }
        }
    }
    
    // 🔥 下载 Live Photo 组件（图片或视频）- 使用高效的 URLSession download
    private func downloadLivePhotoComponent(from urlString: String, isImage: Bool) async throws -> Data {
        guard let url = URL(string: urlString) else {
            throw URLError(.badURL)
        }
        
        // 🔥 使用 URLSession downloadTask 实现高效下载
        // 注意：struct 中不能使用 [weak self]，需要捕获需要的变量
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
            let delegate = MediaPreviewLivePhotoDownloadDelegate(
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
        if player != nil { return }
        if isLoadingInternal { return }
        
        await MainActor.run {
            isLoadingInternal = true
            onLoadingStateChanged?(true)
            loadProgress = 0.0
            loadedBytes = 0
            totalBytes = 0
            loadSpeed = 0.0
        }
        
        guard let root = viewModel.currentRoot else {
            // 🔥 只有真正失败时才设置为 false
            await MainActor.run {
                isLoadingInternal = false
                onLoadingStateChanged?(false)
            }
            return
        }
        
        let cacheKey = "\(root.id)_\(file.id)_full"
        if let cachedData = checkCacheOnly(cacheKey: cacheKey) {
            downloadManager.cleanupTaskCompletely(rootId: root.id, fileId: file.id)
            await createPlayerWithData(cachedData)
            // 🔥 createPlayerWithData 内部会设置加载完成状态
            return
        }
        
        // 🔥 启动断点续传下载，下载完成后会在 setupDownloadObservers 中更新状态
        // 不要在这里设置 onLoadingStateChanged?(false)
        await MainActor.run {
            startResumableDownload()
        }
    }
    
    private func checkCacheOnly(cacheKey: String) -> Data? {
        return viewModel.cacheManager.getFullImage(for: cacheKey)
    }
    
    private func loadFromCache() async {
        guard let root = viewModel.currentRoot else { return }
        let cacheKey = "\(root.id)_\(file.id)_full"
        
        if let cachedData = checkCacheOnly(cacheKey: cacheKey) {
            await createPlayerWithData(cachedData)
        }
    }
    
    private func createPlayerWithData(_ data: Data) async {
        do {
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(file.name.components(separatedBy: ".").last ?? "mp4")
            
            try data.write(to: tempURL)
            
            await MainActor.run {
                self.videoURL = tempURL
                if self.player == nil {
                    self.player = AVPlayer(url: tempURL)
                }
                self.isLoadingInternal = false
                self.onLoadingStateChanged?(false)  // 🔥 同步更新外部状态
                self.loadProgress = 1.0
                self.isLoadingComplete = true
            }
        } catch {
            print("❌ 创建播放器失败: \(error)")
        }
    }
    
    // MARK: - 下载控制
    
    private func startResumableDownload() {
        guard let root = viewModel.currentRoot else { return }
        
        if let existingTask = downloadTask {
            if case .paused = existingTask.state {
                resumeDownload()
            }
            return
        }
        
        downloadProgress = 0.0
        downloadSpeed = 0.0
        downloadedBytes = 0
        downloadTotalBytes = 0
        lastPrintedProgress = -1
        
        let baseURL = "http://\(viewModel.mediaService.serverIP):\(viewModel.mediaService.serverPort)"
        
        let task = downloadManager.startDownload(
            rootId: root.id,
            fileId: file.id,
            fileName: file.name,
            baseURL: baseURL
        )
        
        self.downloadTask = task
        setupDownloadObservers(task: task)
    }
    
    private func pauseDownload() {
        guard let task = downloadTask else { return }
        downloadManager.pauseDownload(task: task)
    }
    
    private func resumeDownload() {
        guard let task = downloadTask else { return }
        downloadManager.resumeDownload(task: task)
    }
    
    private func setupDownloadObservers(task: ResumableDownloadTask) {
        downloadCancellables.removeAll()
        
        downloadProgress = task.progress
        downloadedBytes = task.downloadedBytes
        downloadTotalBytes = task.totalBytes
        downloadSpeed = task.speed
        lastPrintedProgress = (Int(downloadProgress * 100) / 10) * 10
        
        task.$progress
            .receive(on: DispatchQueue.main)
            .sink { [self] progress in
                self.downloadProgress = progress
            }
            .store(in: &downloadCancellables)
        
        task.$downloadedBytes
            .receive(on: DispatchQueue.main)
            .sink { [self] bytes in
                self.downloadedBytes = bytes
            }
            .store(in: &downloadCancellables)
        
        task.$totalBytes
            .receive(on: DispatchQueue.main)
            .sink { [self] bytes in
                self.downloadTotalBytes = bytes
            }
            .store(in: &downloadCancellables)
        
        task.$speed
            .receive(on: DispatchQueue.main)
            .sink { [self] speed in
                self.downloadSpeed = speed
            }
            .store(in: &downloadCancellables)
        
        task.$state
            .receive(on: DispatchQueue.main)
            .sink { state in
                self.downloadState = state
                
                if case .completed = state {
                    if let data = task.downloadedData,
                       let root = self.viewModel.currentRoot {
                        let cacheKey = "\(root.id)_\(self.file.id)_full"
                        self.viewModel.cacheManager.cacheFullImage(data, for: cacheKey)
                    }
                    
                    Task { @MainActor in
                        self.isLoadingInternal = false
                        self.onLoadingStateChanged?(false)  // 🔥 同步更新外部状态
                        self.isLoadingComplete = true
                    }
                    
                    if self.file.type == .video && self.player == nil {
                        Task {
                            await self.loadFromCache()
                        }
                    }
                } else if case .failed(_) = state {
                    Task { @MainActor in
                        self.isLoadingInternal = false
                        self.onLoadingStateChanged?(false)  // 🔥 同步更新外部状态
                    }
                }
            }
            .store(in: &downloadCancellables)
    }
    
    // MARK: - 资源清理
    
    private func cleanupResources() {
        // 使旧的进度回调失效
        currentLoadID = nil
        
        // 重置加载状态，确保视图重新出现时能正常发起新的加载
        isLoadingInternal = false
        downloadState = .waiting
        
        // 停止并清理播放器
        if let player = player {
            player.pause()
            player.replaceCurrentItem(with: nil)
            self.player = nil
        }
        
        // 清理临时视频文件
        if let url = videoURL {
            try? FileManager.default.removeItem(at: url)
        }
        
        // 🔥 清理 Live Photo 临时文件
        if let imageURL = livePhotoImageURL {
            try? FileManager.default.removeItem(at: imageURL)
        }
        if let videoURL = livePhotoVideoURL {
            try? FileManager.default.removeItem(at: videoURL)
        }
        livePhotoImageURL = nil
        livePhotoVideoURL = nil
        livePhoto = nil
        
        // 处理下载任务
        if let task = downloadTask {
            if !isLoadingComplete {
                pauseDownload()
            }
            downloadManager.cleanupTaskFromMemory(task: task)
            downloadTask = nil
        }
        
        downloadCancellables.removeAll()
    }
    
    // MARK: - 格式化方法
    
    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: bytes)
    }
    
    private func formatSpeed(_ bytesPerSecond: Double) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: Int64(bytesPerSecond)) + "/s"
    }
}

// 🔥 MediaPreviewPage Live Photo 高效下载代理
private class MediaPreviewLivePhotoDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    let isImage: Bool
    let onProgress: (Double, Double) -> Void  // (progress, speed)
    let onComplete: (Result<Data, Error>) -> Void
    
    private var lastUpdateTime: Date?
    private var lastBytes: Int64 = 0
    private var hasCompleted = false
    
    init(isImage: Bool, onProgress: @escaping (Double, Double) -> Void, onComplete: @escaping (Result<Data, Error>) -> Void) {
        self.isImage = isImage
        self.onProgress = onProgress
        self.onComplete = onComplete
    }
    
    private func completeOnce(_ result: Result<Data, Error>) {
        guard !hasCompleted else { return }
        hasCompleted = true
        onComplete(result)
    }
    
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            let data = try Data(contentsOf: location)
            onProgress(1.0, 0)
            completeOnce(.success(data))
        } catch {
            completeOnce(.failure(error))
        }
        session.invalidateAndCancel()
    }
    
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let now = Date()
        
        if lastUpdateTime == nil {
            lastUpdateTime = now
        }
        
        if let lastUpdate = lastUpdateTime, now.timeIntervalSince(lastUpdate) >= 0.1 {
            let progress = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
            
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
            completeOnce(.failure(error))
        }
        session.invalidateAndCancel()
    }
}

