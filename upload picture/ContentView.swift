import SwiftUI
import PhotosUI // 导入 PhotosUI 框架
import Photos // 导入 Photos 框架用于处理 Live Photo
import AVFoundation // 导入 AVFoundation 用于处理视频
import AVKit // 导入 AVKit 用于视频播放

// MARK: - 异步信号量（控制并发数）
actor AsyncSemaphore {
    private var count: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []
    
    init(value: Int) {
        self.count = value
    }
    
    func wait() async {
        count -= 1
        if count >= 0 {
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }
    
    func signal() {
        count += 1
        if !waiters.isEmpty {
            let continuation = waiters.removeFirst()
            continuation.resume()
        }
    }
}

// MARK: - 上传进度代理
class UploadDelegate: NSObject, URLSessionTaskDelegate {
    var progressHandler: ((Double, Int64, Int64, Double) -> Void)?
    var startTime: Date?
    
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        if startTime == nil {
            startTime = Date()
        }
        
        let progress = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        let elapsedTime = Date().timeIntervalSince(startTime ?? Date())
        
        DispatchQueue.main.async {
            self.progressHandler?(progress, totalBytesSent, totalBytesExpectedToSend, elapsedTime)
        }
    }
}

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
    
    // Live Photo 相关数据
    var livePhotoImageData: Data?
    var livePhotoVideoURL: URL?
    
    // 上传进度详情
    var uploadSpeed: String = ""
    var uploadedSize: String = ""
    var totalSize: String = ""
    var estimatedTimeRemaining: String = ""
    var elapsedTime: String = ""
    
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

struct ContentView: View {
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var selectedImage: Image?
    @State private var imageData: Data?
    @State private var uploadStatus: String = "未开始上传"
    
    // Live Photo 相关状态
    @State private var livePhoto: PHLivePhoto?
    @State private var isLivePhoto: Bool = false
    @State private var livePhotoVideoURL: URL?
    @State private var livePhotoImageData: Data?
    
    // 视频相关状态
    @State private var isVideo: Bool = false
    @State private var videoURL: URL?
    @State private var videoThumbnail: Image?
    @State private var videoDuration: Double = 0
    
    // 上传进度相关状态
    @State private var uploadProgress: Double = 0
    @State private var uploadSpeed: String = ""
    @State private var uploadedSize: String = ""
    @State private var totalSize: String = ""
    @State private var estimatedTimeRemaining: String = ""
    @State private var elapsedTime: String = ""
    
    // iCloud 下载相关状态
    @State private var isDownloadingFromiCloud: Bool = false
    @State private var iCloudDownloadProgress: Double = 0
    
    // 批量上传相关状态
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var mediaItems: [MediaItem] = []
    @State private var isBatchMode: Bool = false
    @State private var isUploading: Bool = false
    @State private var uploadedCount: Int = 0
    @State private var totalCount: Int = 0
    
    // 加载状态
    @State private var isLoadingMedia: Bool = false
    @State private var loadingProgress: String = ""
    
    // 并发控制
    @State private var maxConcurrentUploads: Int = 3  // 最大并发上传数，可调整
    
    // 替换为您的服务器上传接口URL
    private let serverURL = URL(string: "http://192.168.18.247:8082/image/upload")!
    private let livePhotoUploadURL = URL(string: "http://192.168.18.247:8082/image/upload-livephoto")!
    private let videoUploadURL = URL(string: "http://192.168.18.247:8082/image/upload-video")!
    
    var body: some View {
        VStack {
            // 模式切换
            Picker("上传模式", selection: $isBatchMode) {
                Text("单个上传").tag(false)
                Text("批量上传").tag(true)
            }
            .pickerStyle(.segmented)
            .padding()
            .onChange(of: isBatchMode) {
                // 切换模式时清空状态
                if isBatchMode {
                    resetPhotoStates()
                } else {
                    cleanupBatchTempFiles()
                    mediaItems.removeAll()
                    selectedPhotoItems.removeAll()
                }
            }
            
            if isBatchMode {
                // 批量上传模式
                batchUploadView
            } else {
                // 单个上传模式
                singleUploadView
            }
        }
        .padding()
    }
    
    // MARK: - 单个上传视图
    var singleUploadView: some View {
        VStack {
            // 显示选中的内容
            if isVideo, let videoURL = videoURL {
                // 显示视频
                VideoPlayerView(url: videoURL)
                    .frame(width: 300, height: 300)
                    .cornerRadius(10)
                
                HStack {
                    Text("🎬 视频")
                        .font(.caption)
                        .foregroundColor(.purple)
                    
                    if videoDuration > 0 {
                        Text("时长: \(String(format: "%.1f", videoDuration))秒")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
            } else if isLivePhoto, let livePhoto = livePhoto {
                // 显示 Live Photo
                LivePhotoView(livePhoto: livePhoto)
                    .frame(width: 300, height: 300)
                    .cornerRadius(10)
                
                Text("📸 Live Photo")
                    .font(.caption)
                    .foregroundColor(.blue)
            } else if let selectedImage = selectedImage {
                selectedImage
                    .resizable()
                    .scaledToFit()
                    .frame(width: 300, height: 300)
                
                Text("📷 静态照片")
                    .font(.caption)
                    .foregroundColor(.gray)
            } else {
                Image(systemName: "photo.on.rectangle.angled")
                    .imageScale(.large)
                    .foregroundStyle(.tint)
                Text("选择照片、Live Photo 或视频")
            }
            
            // 支持选择照片、Live Photo 和视频
            PhotosPicker("选择照片/Live Photo/视频", 
                        selection: $selectedPhotoItem,
                        matching: .any(of: [.images, .livePhotos, .videos]))
                .padding(.top)
            
            // 加载进度提示
            if isLoadingMedia {
                HStack(spacing: 8) {
                    ProgressView()
                        .scaleEffect(0.8)
                    Text(loadingProgress)
                        .font(.caption)
                        .foregroundColor(.blue)
                }
                .padding(.top, 8)
                .padding(.horizontal)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Color.blue.opacity(0.1))
                .cornerRadius(8)
            }
            
            // 上传按钮区域
            VStack(spacing: 10) {
                // 第一行：基础上传按钮
                HStack(spacing: 15) {
                    // 根据媒体类型显示不同的上传按钮
                    if isVideo {
                        Button("上传视频") {
                            uploadStatus = "开始上传视频..."
                            Task {
                                await uploadVideo()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.purple)
                        .disabled(videoURL == nil)
                    } else {
            Button("上传图片") {
                if let data = imageData {
                                uploadStatus = "开始上传图片..."
                    Task {
                        await uploadImage(imageData: data)
                    }
                } else {
                    uploadStatus = "请先选择一张图片"
                }
            }
            .buttonStyle(.borderedProminent)
                        .disabled(imageData == nil)
                        
                        // 如果是 Live Photo，显示上传动图按钮
                        if isLivePhoto {
                            Button("上传动图") {
                                uploadStatus = "开始上传动图..."
                                Task {
                                    await uploadLivePhotoVideo()
                                }
                            }
                            .buttonStyle(.bordered)
                            .disabled(livePhotoVideoURL == nil)
                        }
                    }
                }
                
                // 第二行：Live Photo 完整上传按钮
                if isLivePhoto {
                    Button("上传完整Live Photo（图+视频）") {
                        uploadStatus = "开始上传完整Live Photo..."
                        Task {
                            await uploadCompleteLivePhoto()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .disabled(imageData == nil || livePhotoVideoURL == nil)
                }
            }
            .padding()
            
            Text(uploadStatus)
                .padding()
                .multilineTextAlignment(.center)
            
            // iCloud 下载进度显示
            if isDownloadingFromiCloud {
                VStack(spacing: 8) {
                    HStack {
                        ProgressView()
                            .scaleEffect(0.8)
                        Text("正在从 iCloud 下载...")
                            .font(.caption)
                            .foregroundColor(.blue)
                    }
                    
                    if iCloudDownloadProgress > 0 {
                        ProgressView(value: iCloudDownloadProgress)
                            .progressViewStyle(LinearProgressViewStyle())
                            .padding(.horizontal)
                        
                        Text("下载进度: \(Int(iCloudDownloadProgress * 100))%")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
                .padding()
                .background(Color.blue.opacity(0.1))
                .cornerRadius(10)
                .padding(.horizontal)
            }
            
            // 上传进度显示
            if uploadProgress > 0 && uploadProgress < 1 {
                VStack(spacing: 8) {
                    ProgressView(value: uploadProgress)
                        .progressViewStyle(LinearProgressViewStyle())
                        .padding(.horizontal)
                    
                    HStack {
                        Text("进度: \(Int(uploadProgress * 100))%")
                            .font(.caption)
                        Spacer()
                        Text("\(uploadedSize) / \(totalSize)")
                            .font(.caption)
                    }
                    .padding(.horizontal)
                    
                    HStack {
                        Text("速度: \(uploadSpeed)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("已用时间: \(elapsedTime)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal)
                    
                    if !estimatedTimeRemaining.isEmpty {
                        Text("预计剩余: \(estimatedTimeRemaining)")
                            .font(.caption2)
                            .foregroundColor(.blue)
                    }
        }
        .padding()
                .background(Color.gray.opacity(0.1))
                .cornerRadius(10)
                .padding(.horizontal)
            }
        }
        // 当 selectedPhotoItem 发生变化时，异步加载 Data 和 Image
        .onChange(of: selectedPhotoItem) {
            Task {
                print("触发selectedPhotoItem")
                await loadSelectedPhoto()
            }
        }
    }
    
    // MARK: - 批量上传视图
    var batchUploadView: some View {
        VStack {
            // 选择按钮
            PhotosPicker(selection: $selectedPhotoItems,
                        maxSelectionCount: 1000,  // 设置一个很大的数值（iOS 某些版本 nil 可能不生效）
                        matching: .any(of: [.images, .livePhotos, .videos])) {
                HStack {
                    Image(systemName: "photo.on.rectangle.angled")
                    Text("选择多个文件（最多1000个）")
                }
                .font(.headline)
                .foregroundColor(.blue)
                .padding()
                .background(Color.blue.opacity(0.1))
                .cornerRadius(10)
            }
            .onChange(of: selectedPhotoItems) {
                Task {
                    await loadBatchMedia()
                }
            }
            
            // 加载进度提示
            if isLoadingMedia {
                VStack(spacing: 8) {
                    HStack {
                        ProgressView()
                            .scaleEffect(0.8)
                        Text("正在加载文件...")
                            .font(.subheadline)
                            .foregroundColor(.blue)
                    }
                    
                    if !loadingProgress.isEmpty {
                        Text(loadingProgress)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    
                    Text("💡 提示：大视频文件加载较慢，请耐心等待")
                        .font(.caption2)
                        .foregroundColor(.orange)
                }
                .padding()
                .background(Color.blue.opacity(0.1))
                .cornerRadius(10)
                .padding(.horizontal)
            }
            
            // 选择统计
            if !selectedPhotoItems.isEmpty && !isLoadingMedia {
                VStack(spacing: 4) {
                    Text("已选中 \(selectedPhotoItems.count) 个文件")
                        .font(.caption)
                        .foregroundColor(.blue)
                    
                    if selectedPhotoItems.count > 100 {
                        Text("⚠️ 选择了大量文件，加载可能需要较长时间")
                            .font(.caption2)
                            .foregroundColor(.orange)
                    }
                }
                .padding(.top, 8)
            }
            
            // 已选择的文件列表
            if !mediaItems.isEmpty {
                VStack(spacing: 4) {
                    Text("已加载 \(mediaItems.count) 个文件")
                        .font(.headline)
                    
                    if selectedPhotoItems.count != mediaItems.count {
                        Text("⚠️ 加载不完整：期望 \(selectedPhotoItems.count) 个，实际 \(mediaItems.count) 个")
                            .font(.caption)
                            .foregroundColor(.red)
                        
                        Button("重新加载") {
                            Task {
                                await loadBatchMedia()
                            }
                        }
                        .font(.caption)
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.top)
                
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(mediaItems.indices, id: \.self) { index in
                            MediaItemRow(item: mediaItems[index], index: index) {
                                mediaItems.remove(at: index)
                            }
                        }
                    }
                    .padding()
                }
                .frame(maxHeight: 400)
                
                // 并发数控制
                if !isUploading {
                    VStack(spacing: 8) {
                        HStack {
                            Text("并发上传数:")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                            
                            Spacer()
                            
                            Stepper("\(maxConcurrentUploads) 个", value: $maxConcurrentUploads, in: 1...5)
                                .font(.subheadline)
                        }
                        
                        Text("同时上传 \(maxConcurrentUploads) 个文件，数值越大速度越快但占用资源越多")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .background(Color.gray.opacity(0.1))
                    .cornerRadius(8)
                    .padding(.horizontal)
                }
                
                // 批量上传按钮
                VStack(spacing: 10) {
                    if isUploading {
                        VStack {
                            ProgressView(value: Double(uploadedCount), total: Double(totalCount))
                                .progressViewStyle(.linear)
                            
                            Text("\(uploadedCount) / \(totalCount) 已上传")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            
                            Text("并发数: \(maxConcurrentUploads)")
                                .font(.caption2)
                                .foregroundColor(.blue)
                        }
                        .padding()
                    } else {
                        Button(action: {
                            Task {
                                await batchUpload()
                            }
                        }) {
                            HStack {
                                Image(systemName: "icloud.and.arrow.up")
                                Text("批量上传全部")
                            }
                            .font(.headline)
                            .foregroundColor(.white)
                            .padding()
                            .frame(maxWidth: .infinity)
                            .background(Color.blue)
                            .cornerRadius(10)
                        }
                        .disabled(mediaItems.isEmpty)
                        
                        Button(action: {
                            cleanupBatchTempFiles()
                            mediaItems.removeAll()
                            selectedPhotoItems.removeAll()
                        }) {
                            HStack {
                                Image(systemName: "trash")
                                Text("清空列表")
                            }
                            .font(.subheadline)
                            .foregroundColor(.red)
                        }
                        .disabled(mediaItems.isEmpty)
                    }
                }
                .padding()
            } else {
                Spacer()
                VStack(spacing: 20) {
                    Image(systemName: "photo.stack")
                        .font(.system(size: 60))
                        .foregroundColor(.gray)
                    Text("选择要批量上传的文件")
                        .foregroundColor(.gray)
                }
                Spacer()
            }
        }
    }
    
    // 加载选中的媒体（照片、Live Photo 或视频）
    private func loadSelectedPhoto() async {
        guard let selectedPhotoItem = selectedPhotoItem else {
            resetPhotoStates()
            return
        }
        
        // 设置加载状态
        isLoadingMedia = true
        loadingProgress = "正在加载文件..."
        
        print("进入loadSelectedPhoto方法")
        // 首先尝试加载为视频
        if let movie = try? await selectedPhotoItem.loadTransferable(type: VideoTransferable.self) {
            // 这是一个视频
            print("开始加载视频")
            self.isVideo = true
            self.isLivePhoto = false
            self.videoURL = movie.url
            
            // 获取视频信息
            await extractVideoInfo(from: movie.url)
            print("✅ 成功加载视频")
            
        } else if let livePhoto = try? await selectedPhotoItem.loadTransferable(type: PHLivePhoto.self) {
            // 这是一个 Live Photo
            self.isVideo = false
            self.isLivePhoto = true
            self.livePhoto = livePhoto
            print("✅ 成功加载 Live Photo")
            
            // 获取 Live Photo 的资源（图片和视频）
            await extractLivePhotoResources()
            
        } else if let data = try? await selectedPhotoItem.loadTransferable(type: Data.self) {
            // 这是一个普通照片
            self.isVideo = false
            self.isLivePhoto = false
            self.livePhoto = nil
            self.imageData = data
            
                    if let uiImage = UIImage(data: data) {
                        self.selectedImage = Image(uiImage: uiImage)
                print("✅ 成功加载普通照片")
                    } else {
                print("❌ 无法将 Data 转换为 UIImage")
                        self.selectedImage = nil
                    }
                } else {
            print("❌ 加载媒体失败")
            resetPhotoStates()
        }
        
        // 完成加载，重置加载状态
        isLoadingMedia = false
        loadingProgress = ""
    }
    
    // 提取视频信息（时长、缩略图等）
    private func extractVideoInfo(from url: URL) async {
        // 使用 AVURLAsset 代替已弃用的 AVAsset(url:)
        let asset = AVURLAsset(url: url)
        
        // 获取视频时长
        if let duration = try? await asset.load(.duration) {
            self.videoDuration = CMTimeGetSeconds(duration)
            print("📹 视频时长: \(String(format: "%.1f", videoDuration))秒")
        }
        
        // 生成缩略图
        let imageGenerator = AVAssetImageGenerator(asset: asset)
        imageGenerator.appliesPreferredTrackTransform = true
        
        // 使用新的异步 API 生成缩略图（iOS 16.0+）
        if #available(iOS 16.0, *) {
            // 使用 Task-based API
            do {
                let (cgImage, _) = try await imageGenerator.image(at: .zero)
                let uiImage = UIImage(cgImage: cgImage)
                await MainActor.run {
                    self.videoThumbnail = Image(uiImage: uiImage)
                }
                print("✅ 生成视频缩略图成功")
            } catch {
                print("❌ 生成视频缩略图失败: \(error.localizedDescription)")
            }
        } else {
            // 向后兼容旧版本
            await generateThumbnailLegacy(imageGenerator: imageGenerator)
        }
    }
    
    // 兼容旧版本的缩略图生成方法
    private func generateThumbnailLegacy(imageGenerator: AVAssetImageGenerator) async {
        await withCheckedContinuation { continuation in
            imageGenerator.generateCGImagesAsynchronously(forTimes: [NSValue(time: .zero)]) { _, image, _, result, error in
                if result == .succeeded, let image = image {
                    let uiImage = UIImage(cgImage: image)
                    DispatchQueue.main.async {
                        self.videoThumbnail = Image(uiImage: uiImage)
                    }
                    print("✅ 生成视频缩略图成功")
                } else if let error = error {
                    print("❌ 生成视频缩略图失败: \(error.localizedDescription)")
                }
                continuation.resume()
            }
        }
    }
    
    // 提取 Live Photo 的图片和视频资源
    private func extractLivePhotoResources() async {
        guard let photoItem = selectedPhotoItem else { return }
        
        // 方法1: 尝试通过 asset identifier 获取（如果可用）
        if let assetIdentifier = photoItem.itemIdentifier {
            print("🔍 使用 asset identifier 方式提取资源")
            await extractResourcesViaAsset(assetIdentifier: assetIdentifier)
        } else {
            // 方法2: 使用 PHLivePhoto 资源直接提取
            print("🔍 使用 PHLivePhoto 资源方式提取")
            await extractResourcesDirectly()
        }
    }
    
    // 通过 Asset Identifier 提取资源
    private func extractResourcesViaAsset(assetIdentifier: String) async {
        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [assetIdentifier], options: nil)
        guard let asset = fetchResult.firstObject else {
            print("❌ 无法获取 PHAsset")
            await extractResourcesDirectly() // 降级到直接提取方式
            return
        }
        
        // 检查是否有相册访问权限
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status != .authorized {
            print("⚠️ 需要相册访问权限来读取 Live Photo 资源")
            let newStatus = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            if newStatus != .authorized {
                print("❌ 未授予相册访问权限")
                await extractResourcesDirectly() // 降级到直接提取方式
                return
            }
        }
        
        // 获取 Live Photo 的图片资源
        let imageManager = PHImageManager.default()
        let imageOptions = PHImageRequestOptions()
        imageOptions.isSynchronous = false
        imageOptions.deliveryMode = .highQualityFormat
        imageOptions.isNetworkAccessAllowed = true
        
        // 添加 iCloud 下载进度监听
        imageOptions.progressHandler = { progress, error, stop, info in
            DispatchQueue.main.async {
                if progress > 0 && progress < 1 {
                    self.isDownloadingFromiCloud = true
                    self.iCloudDownloadProgress = progress
                    print("📥 从 iCloud 下载图片中... \(Int(progress * 100))%")
                } else if progress >= 1 {
                    self.isDownloadingFromiCloud = false
                    print("✅ iCloud 图片下载完成")
                }
                
                if let error = error {
                    print("❌ iCloud 下载失败: \(error.localizedDescription)")
                    self.isDownloadingFromiCloud = false
                }
            }
        }
        
        imageManager.requestImageDataAndOrientation(for: asset, options: imageOptions) { data, _, _, _ in
            DispatchQueue.main.async {
                self.isDownloadingFromiCloud = false
                
                if let data = data {
                    self.livePhotoImageData = data
                    if let uiImage = UIImage(data: data) {
                        self.selectedImage = Image(uiImage: uiImage)
                    }
                    self.imageData = data
                    print("✅ 提取 Live Photo 图片资源成功，大小: \(data.count) 字节")
                } else {
                    print("⚠️ 通过 Asset 方式提取图片失败，尝试其他方式")
                }
            }
        }
        
        // 获取 Live Photo 的视频资源
        let videoOptions = PHVideoRequestOptions()
        videoOptions.isNetworkAccessAllowed = true
        videoOptions.deliveryMode = .highQualityFormat
        
        // 添加视频 iCloud 下载进度监听
        videoOptions.progressHandler = { progress, error, stop, info in
            DispatchQueue.main.async {
                if progress > 0 && progress < 1 {
                    self.isDownloadingFromiCloud = true
                    self.iCloudDownloadProgress = progress
                    print("📥 从 iCloud 下载视频中... \(Int(progress * 100))%")
                } else if progress >= 1 {
                    self.isDownloadingFromiCloud = false
                    print("✅ iCloud 视频下载完成")
                }
                
                if let error = error {
                    print("❌ iCloud 视频下载失败: \(error.localizedDescription)")
                    self.isDownloadingFromiCloud = false
                }
            }
        }
        
        imageManager.requestAVAsset(forVideo: asset, options: videoOptions) { avAsset, _, _ in
            if let urlAsset = avAsset as? AVURLAsset {
                self.livePhotoVideoURL = urlAsset.url
                print("✅ 提取 Live Photo 视频资源成功: \(urlAsset.url.path)")
            } else {
                print("❌ 无法提取 Live Photo 视频资源")
            }
        }
    }
    
    // 直接从 PhotosPickerItem 提取资源（备用方案）
    private func extractResourcesDirectly() async {
        guard let photoItem = selectedPhotoItem else { return }
        
        // 提取图片数据
        if let imageData = try? await photoItem.loadTransferable(type: Data.self) {
            self.livePhotoImageData = imageData
            self.imageData = imageData
            
            if let uiImage = UIImage(data: imageData) {
                self.selectedImage = Image(uiImage: uiImage)
            }
            print("✅ 直接提取 Live Photo 图片资源成功，大小: \(imageData.count) 字节")
        } else {
            print("⚠️ 无法直接提取图片数据")
        }
        
        // 尝试导出 Live Photo 到临时文件
        if let livePhoto = self.livePhoto {
            await exportLivePhotoToTemporaryFiles(livePhoto: livePhoto)
        }
    }
    
    // 将 Live Photo 导出到临时文件
    private func exportLivePhotoToTemporaryFiles(livePhoto: PHLivePhoto) async {
        print("📦 尝试将 Live Photo 导出到临时文件...")
        
        // 使用 PHAssetResource 获取资源
        let resources = PHAssetResource.assetResources(for: livePhoto)
        
        for resource in resources {
            let resourceType = resource.type
            print("📄 发现资源类型: \(resourceType.rawValue)")
            
            if resourceType == .photo {
                // 这是图片资源
                await extractPhotoResource(resource: resource)
            } else if resourceType == .pairedVideo {
                // 这是配对的视频资源
                await extractVideoResource(resource: resource)
            }
        }
    }
    
    // 提取照片资源
    private func extractPhotoResource(resource: PHAssetResource) async {
        let tempImageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("livephoto_image_\(UUID().uuidString)")
            .appendingPathExtension(resource.uniformTypeIdentifier.split(separator: ".").last.map(String.init) ?? "heic")
        
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        
        // 添加 iCloud 下载进度监听
        options.progressHandler = { progress in
            DispatchQueue.main.async {
                if progress > 0 && progress < 1 {
                    self.isDownloadingFromiCloud = true
                    self.iCloudDownloadProgress = progress
                    print("📥 从 iCloud 下载 Live Photo 图片... \(Int(progress * 100))%")
                } else if progress >= 1 {
                    self.isDownloadingFromiCloud = false
                    print("✅ iCloud 图片下载完成")
                }
            }
        }
        
        await withCheckedContinuation { continuation in
            PHAssetResourceManager.default().writeData(for: resource, toFile: tempImageURL, options: options) { error in
                DispatchQueue.main.async {
                    self.isDownloadingFromiCloud = false
                }
                if let error = error {
                    print("❌ 提取图片资源失败: \(error.localizedDescription)")
                } else {
                    if let imageData = try? Data(contentsOf: tempImageURL) {
                        DispatchQueue.main.async {
                            self.livePhotoImageData = imageData
                            self.imageData = imageData
                            if let uiImage = UIImage(data: imageData) {
                                self.selectedImage = Image(uiImage: uiImage)
                            }
                        }
                        print("✅ 提取 Live Photo 图片资源成功，大小: \(imageData.count) 字节")
                    }
                    // 清理临时文件
                    try? FileManager.default.removeItem(at: tempImageURL)
                }
                continuation.resume()
            }
        }
    }
    
    // 提取视频资源
    private func extractVideoResource(resource: PHAssetResource) async {
        let tempVideoURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("livephoto_video_\(UUID().uuidString).mov")
        
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        
        // 添加 iCloud 下载进度监听
        options.progressHandler = { progress in
            DispatchQueue.main.async {
                if progress > 0 && progress < 1 {
                    self.isDownloadingFromiCloud = true
                    self.iCloudDownloadProgress = progress
                    print("📥 从 iCloud 下载 Live Photo 视频... \(Int(progress * 100))%")
                } else if progress >= 1 {
                    self.isDownloadingFromiCloud = false
                    print("✅ iCloud 视频下载完成")
                }
            }
        }
        
        await withCheckedContinuation { continuation in
            PHAssetResourceManager.default().writeData(for: resource, toFile: tempVideoURL, options: options) { error in
                DispatchQueue.main.async {
                    self.isDownloadingFromiCloud = false
                }
                if let error = error {
                    print("❌ 提取视频资源失败: \(error.localizedDescription)")
                } else {
                    DispatchQueue.main.async {
                        self.livePhotoVideoURL = tempVideoURL
                    }
                    print("✅ 提取 Live Photo 视频资源成功: \(tempVideoURL.path)")
                    print("📹 视频文件大小: \((try? FileManager.default.attributesOfItem(atPath: tempVideoURL.path)[.size] as? Int64) ?? 0) 字节")
                }
                continuation.resume()
            }
        }
    }
    
    // 重置照片状态
    private func resetPhotoStates() {
        // 清理临时视频文件（Live Photo）
        if let videoURL = self.livePhotoVideoURL,
           videoURL.path.contains(FileManager.default.temporaryDirectory.path) {
            try? FileManager.default.removeItem(at: videoURL)
            print("🗑️ 清理 Live Photo 临时视频文件")
        }
        
        // 清理视频临时文件
        if let videoURL = self.videoURL,
           videoURL.path.contains(FileManager.default.temporaryDirectory.path) {
            try? FileManager.default.removeItem(at: videoURL)
            print("🗑️ 清理视频临时文件")
        }
        
        // 重置所有状态
                    self.imageData = nil
                    self.selectedImage = nil
        self.livePhoto = nil
        self.isLivePhoto = false
        self.livePhotoVideoURL = nil
        self.livePhotoImageData = nil
        self.isVideo = false
        self.videoURL = nil
        self.videoThumbnail = nil
        self.videoDuration = 0
    }
    
    // MARK: - 批量上传功能
    
    // 获取照片/视频的原始文件名
    private func getFileName(from photoItem: PhotosPickerItem, asset: PHAsset? = nil) -> String {
        // 方法1: 如果有 PHAsset，从 PHAssetResource 获取
        if let asset = asset {
            let resources = PHAssetResource.assetResources(for: asset)
            if let resource = resources.first {
                return resource.originalFilename
            }
        }
        
        // 方法2: 如果有 itemIdentifier，尝试获取
        if let assetIdentifier = photoItem.itemIdentifier {
            let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [assetIdentifier], options: nil)
            if let asset = fetchResult.firstObject {
                let resources = PHAssetResource.assetResources(for: asset)
                if let resource = resources.first {
                    return resource.originalFilename
                }
            }
        }
        
        // 方法3: 使用默认名称
        return "file_\(UUID().uuidString.prefix(8))"
    }
    
    // 从 URL 获取文件名
    private func getFileName(from url: URL) -> String {
        return url.lastPathComponent
    }
    
    // 批量加载媒体
    private func loadBatchMedia() async {
        // 设置加载状态
        isLoadingMedia = true
        mediaItems.removeAll()
        
        print("📦 开始批量加载，共选择 \(selectedPhotoItems.count) 个文件")
        
        for (index, photoItem) in selectedPhotoItems.enumerated() {
            // 更新UI进度
            let progress = "正在加载 \(index + 1)/\(selectedPhotoItems.count)"
            loadingProgress = progress
            print("⏳ \(progress)...")
            // 尝试加载为视频
            if let movie = try? await photoItem.loadTransferable(type: VideoTransferable.self) {
                let asset = AVURLAsset(url: movie.url)
                var duration: Double = 0
                var thumbnail: Image?
                
                // 获取时长
                if let dur = try? await asset.load(.duration) {
                    duration = CMTimeGetSeconds(dur)
                }
                
                // 生成缩略图
                let imageGenerator = AVAssetImageGenerator(asset: asset)
                imageGenerator.appliesPreferredTrackTransform = true
                
                if #available(iOS 16.0, *) {
                    if let (cgImage, _) = try? await imageGenerator.image(at: .zero) {
                        thumbnail = Image(uiImage: UIImage(cgImage: cgImage))
                    }
                }
                
                // 获取视频文件名
                let fileName = getFileName(from: movie.url)
                
                let item = MediaItem(
                    type: .video,
                    thumbnail: thumbnail,
                    url: movie.url,
                    duration: duration,
                    fileName: fileName
                )
                mediaItems.append(item)
                print("✅ 加载视频: \(duration)秒, 文件名: \(fileName)")
                
            } else if let livePhoto = try? await photoItem.loadTransferable(type: PHLivePhoto.self) {
                // Live Photo - 需要提取图片和视频资源
                var imageData: Data?
                var videoURL: URL?
                var thumbnail: Image?
                
                // 获取 PHAsset
                if let assetIdentifier = photoItem.itemIdentifier {
                    print("🔍 批量加载: 使用 PHAsset 方式提取 Live Photo")
                    let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [assetIdentifier], options: nil)
                    if let asset = fetchResult.firstObject {
                        // 提取图片资源
                        let imageManager = PHImageManager.default()
                        let imageOptions = PHImageRequestOptions()
                        imageOptions.isSynchronous = true
                        imageOptions.deliveryMode = .highQualityFormat
                        imageOptions.isNetworkAccessAllowed = true
                        
                        // 添加 iCloud 下载进度处理
                        imageOptions.progressHandler = { progress, error, stop, info in
                            DispatchQueue.main.async {
                                if progress > 0 && progress < 1 {
                                    print("📥 批量加载: 从 iCloud 下载图片 \(Int(progress * 100))%")
                                }
                            }
                        }
                        
                        imageManager.requestImageDataAndOrientation(for: asset, options: imageOptions) { data, _, _, _ in
                            imageData = data
                            if let data = data, let uiImage = UIImage(data: data) {
                                thumbnail = Image(uiImage: uiImage)
                            }
                        }
                        
                        // 提取视频资源 - 使用 continuation 代替信号量
                        videoURL = await withCheckedContinuation { continuation in
                            let videoOptions = PHVideoRequestOptions()
                            videoOptions.isNetworkAccessAllowed = true
                            videoOptions.deliveryMode = .highQualityFormat
                            
                            // 添加 iCloud 下载进度处理
                            videoOptions.progressHandler = { progress, error, stop, info in
                                DispatchQueue.main.async {
                                    if progress > 0 && progress < 1 {
                                        print("📥 批量加载: 从 iCloud 下载视频 \(Int(progress * 100))%")
                                    }
                                }
                            }
                            
                            imageManager.requestAVAsset(forVideo: asset, options: videoOptions) { avAsset, _, _ in
                                if let urlAsset = avAsset as? AVURLAsset {
                                    print("✅ 批量加载: 通过 PHAsset 成功获取视频 URL")
                                    continuation.resume(returning: urlAsset.url)
                                } else {
                                    print("⚠️ 批量加载: 通过 PHAsset 获取视频失败")
                                    continuation.resume(returning: nil)
                                }
                            }
                        }
                    } else {
                        print("⚠️ 批量加载: 无法从 fetchResult 获取 PHAsset")
                    }
                } else {
                    print("⚠️ 批量加载: itemIdentifier 为 nil，无法使用 PHAsset 方式")
                }
                
                // 如果没有通过 asset identifier 获取到，尝试从 PHAssetResource 获取
                print("🔍 批量加载: 检查是否需要降级 - imageData=\(imageData != nil), videoURL=\(videoURL != nil)")
                if imageData == nil || videoURL == nil {
                    print("⚠️ 批量加载: 降级使用 PHAssetResource 方式提取")
                    let resources = PHAssetResource.assetResources(for: livePhoto)
                    
                    for resource in resources {
                        if resource.type == .photo && imageData == nil {
                            print("📸 批量加载: 使用 PHAssetResource 提取图片资源")
                            let tempImageURL = FileManager.default.temporaryDirectory
                                .appendingPathComponent("batch_livephoto_image_\(UUID().uuidString).heic")
                            
                            // 创建 PHAssetResourceRequestOptions 以支持 iCloud 下载进度
                            let resourceOptions = PHAssetResourceRequestOptions()
                            resourceOptions.isNetworkAccessAllowed = true
                            resourceOptions.progressHandler = { progress in
                                DispatchQueue.main.async {
                                    if progress > 0 && progress < 1 {
                                        print("📥 批量加载 Live Photo 图片: 从 iCloud 下载 \(Int(progress * 100))%")
                                    }
                                }
                            }
                            
                            // 使用 continuation 代替信号量
                            let result: (data: Data?, thumbnail: Image?)? = await withCheckedContinuation { continuation in
                                PHAssetResourceManager.default().writeData(for: resource, toFile: tempImageURL, options: resourceOptions) { error in
                                    if error == nil, let data = try? Data(contentsOf: tempImageURL) {
                                        let thumb = UIImage(data: data).map { Image(uiImage: $0) }
                                        continuation.resume(returning: (data, thumb))
                                    } else {
                                        continuation.resume(returning: nil)
                                    }
                                    try? FileManager.default.removeItem(at: tempImageURL)
                                }
                            }
                            
                            if let result = result {
                                imageData = result.data
                                thumbnail = result.thumbnail
                            }
                            
                        } else if resource.type == .pairedVideo && videoURL == nil {
                            print("🎬 批量加载: 使用 PHAssetResource 提取视频资源")
                            let tempVideoURL = FileManager.default.temporaryDirectory
                                .appendingPathComponent("batch_livephoto_video_\(UUID().uuidString).mov")
                            
                            // 创建 PHAssetResourceRequestOptions 以支持 iCloud 下载进度
                            let resourceOptions = PHAssetResourceRequestOptions()
                            resourceOptions.isNetworkAccessAllowed = true
                            resourceOptions.progressHandler = { progress in
                                DispatchQueue.main.async {
                                    if progress > 0 && progress < 1 {
                                        print("📥 批量加载 Live Photo 视频: 从 iCloud 下载 \(Int(progress * 100))%")
                                    }
                                }
                            }
                            
                            // 使用 continuation 代替信号量
                            videoURL = await withCheckedContinuation { continuation in
                                PHAssetResourceManager.default().writeData(for: resource, toFile: tempVideoURL, options: resourceOptions) { error in
                                    if error == nil {
                                        print("✅ 批量加载: PHAssetResource 视频提取成功")
                                        continuation.resume(returning: tempVideoURL)
                                    } else {
                                        print("❌ 批量加载: PHAssetResource 视频提取失败: \(error?.localizedDescription ?? "未知错误")")
                                        continuation.resume(returning: nil)
                                    }
                                }
                            }
                        }
                    }
                } else {
                    print("✅ 批量加载: 无需降级，已成功获取 imageData 和 videoURL")
                }
                
                // 获取 Live Photo 文件名
                let fileName = getFileName(from: photoItem)
                
                let item = MediaItem(
                    type: .livePhoto,
                    thumbnail: thumbnail,
                    fileName: fileName,
                    livePhotoImageData: imageData,
                    livePhotoVideoURL: videoURL
                )
                mediaItems.append(item)
                print("✅ 加载 Live Photo: 图片=\(imageData?.count ?? 0)字节, 视频=\(videoURL != nil), 文件名: \(fileName)")
                
            } else if let data = try? await photoItem.loadTransferable(type: Data.self) {
                // 普通图片
                var thumbnail: Image?
                if let uiImage = UIImage(data: data) {
                    thumbnail = Image(uiImage: uiImage)
                }
                
                // 获取图片文件名
                let fileName = getFileName(from: photoItem)
                
                let item = MediaItem(
                    type: .image,
                    thumbnail: thumbnail,
                    data: data,
                    fileName: fileName
                )
                mediaItems.append(item)
                print("✅ 加载图片: \(data.count) 字节, 文件名: \(fileName)")
            }
        }
        
        // 完成加载，更新UI状态
        isLoadingMedia = false
        loadingProgress = ""
        print("📦 批量加载完成，共 \(mediaItems.count) 个文件")
    }
    
    // 批量上传（并发版本）
    private func batchUpload() async {
        isUploading = true
        uploadedCount = 0
        totalCount = mediaItems.count
        
        print("🚀 开始批量上传，共 \(totalCount) 个文件，并发数: \(maxConcurrentUploads)")
        
        // 创建信号量控制并发数
        let semaphore = AsyncSemaphore(value: maxConcurrentUploads)
        
        // 使用 TaskGroup 进行并发上传
        await withTaskGroup(of: (Int, Result<Void, Error>).self) { group in
            // 为每个文件添加上传任务
            for index in mediaItems.indices {
                let item = mediaItems[index]
                
                group.addTask {
                    // 等待信号量（控制并发数）
                    await semaphore.wait()
                    
                    // 更新状态为上传中
                    await MainActor.run {
                        self.mediaItems[index].uploadStatus = .uploading
                        print("📤 开始上传第 \(index + 1) 个文件: \(item.type)")
                    }
                    
                    // 执行上传
                    let result: Result<Void, Error>
                    do {
                        switch item.type {
                        case .image:
                            if let data = item.data {
                                try await self.uploadSingleImage(data: data, fileName: item.fileName)
                            }
                            
                        case .video:
                            if let url = item.url {
                                try await self.uploadSingleVideo(url: url, fileName: item.fileName) { progress, speed, uploadedSize, totalSize, estimatedTime, elapsedTime in
                                    Task { @MainActor in
                                        self.mediaItems[index].uploadProgress = progress
                                        self.mediaItems[index].uploadSpeed = speed
                                        self.mediaItems[index].uploadedSize = uploadedSize
                                        self.mediaItems[index].totalSize = totalSize
                                        self.mediaItems[index].estimatedTimeRemaining = estimatedTime
                                        self.mediaItems[index].elapsedTime = elapsedTime
                                    }
                                }
                            }
                            
                        case .livePhoto:
                            if let imageData = item.livePhotoImageData,
                               let videoURL = item.livePhotoVideoURL {
                                try await self.uploadSingleLivePhoto(imageData: imageData, videoURL: videoURL, fileName: item.fileName)
                            } else {
                                throw NSError(domain: "LivePhotoUpload", code: -1,
                                            userInfo: [NSLocalizedDescriptionKey: "Live Photo 数据不完整"])
                            }
                        }
                        result = .success(())
                    } catch {
                        result = .failure(error)
                    }
                    
                    // 释放信号量
                    await semaphore.signal()
                    
                    return (index, result)
                }
            }
            
            // 收集上传结果
            for await (index, result) in group {
                await MainActor.run {
                    switch result {
                    case .success:
                        self.mediaItems[index].uploadStatus = .success
                        self.mediaItems[index].uploadProgress = 1.0
                        print("✅ 第 \(index + 1) 个文件上传成功")
                        
                    case .failure(let error):
                        self.mediaItems[index].uploadStatus = .failed(error.localizedDescription)
                        self.mediaItems[index].uploadProgress = 0
                        print("❌ 第 \(index + 1) 个文件上传失败: \(error.localizedDescription)")
                    }
                    
                    self.uploadedCount += 1
                    print("📊 进度: \(self.uploadedCount)/\(self.totalCount)")
                }
            }
        }
        
        isUploading = false
        print("🎉 批量上传完成！成功: \(mediaItems.filter { $0.uploadStatus == .success }.count)/\(totalCount)")
        
        // 清理批量上传的临时 Live Photo 视频文件
        cleanupBatchTempFiles()
    }
    
    // 清理批量上传的临时文件
    private func cleanupBatchTempFiles() {
        for item in mediaItems where item.type == .livePhoto {
            if let videoURL = item.livePhotoVideoURL,
               videoURL.path.contains(FileManager.default.temporaryDirectory.path) {
                try? FileManager.default.removeItem(at: videoURL)
                print("🗑️ 清理 Live Photo 临时视频文件: \(videoURL.lastPathComponent)")
            }
        }
    }
    
    // 上传单个图片（返回结果）
    private func uploadSingleImage(data: Data, fileName: String = "image.jpg") async throws {
        // 确保文件名不为空
        let actualFileName = fileName.isEmpty ? "image_\(UUID().uuidString.prefix(8)).jpg" : fileName
        
        print("📤 准备上传图片: \(actualFileName), 大小: \(data.count) 字节")
        
        let boundary = UUID().uuidString
        var request = URLRequest(url: serverURL)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        
        // 确定文件扩展名和 Content-Type
        let ext = (actualFileName as NSString).pathExtension.lowercased()
        let contentType: String
        
        // 如果没有扩展名，尝试从数据判断
        if ext.isEmpty {
            // 检查数据头来判断图片类型
            if data.count >= 2 {
                let header = data.prefix(2)
                if header[0] == 0xFF && header[1] == 0xD8 {
                    contentType = "image/jpeg"
                } else if header[0] == 0x89 && header[1] == 0x50 {
                    contentType = "image/png"
                } else {
                    contentType = "image/jpeg"  // 默认
                }
            } else {
                contentType = "image/jpeg"
            }
        } else if ext == "heic" || ext == "heif" {
            contentType = "image/heic"
        } else if ext == "png" {
            contentType = "image/png"
        } else {
            contentType = "image/jpeg"
        }
        
        print("   文件类型: \(ext), Content-Type: \(contentType)")
        
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(actualFileName)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(contentType)\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        
        print("   请求体大小: \(body.count) 字节")
        print("   上传URL: \(serverURL)")
        
        let (responseData, response) = try await URLSession.shared.upload(for: request, from: body)
        
        // 详细的响应日志
        if let httpResponse = response as? HTTPURLResponse {
            print("   服务器响应状态码: \(httpResponse.statusCode)")
            
            if let responseString = String(data: responseData, encoding: .utf8) {
                print("   服务器响应内容: \(responseString)")
            }
            
            if !(200...299).contains(httpResponse.statusCode) {
                let errorMessage = String(data: responseData, encoding: .utf8) ?? "未知错误"
                print("❌ 图片上传失败: HTTP \(httpResponse.statusCode) - \(errorMessage)")
                throw NSError(domain: "UploadError", code: httpResponse.statusCode, 
                            userInfo: [NSLocalizedDescriptionKey: "服务器返回错误: HTTP \(httpResponse.statusCode) - \(errorMessage)"])
            }
        } else {
            print("❌ 无法解析HTTP响应")
            throw URLError(.badServerResponse)
        }
        
        print("✅ 上传图片成功: \(actualFileName)")
    }
    
    // 上传单个视频（返回结果）
    private func uploadSingleVideo(url: URL, fileName: String? = nil, progressHandler: ((Double, String, String, String, String, String) -> Void)? = nil) async throws {
        guard let videoData = try? Data(contentsOf: url) else {
            throw URLError(.cannotLoadFromNetwork)
        }
        
        // 使用传入的文件名，如果没有则使用 URL 的文件名
        let filename = fileName ?? url.lastPathComponent
        let fileExtension = (filename as NSString).pathExtension.lowercased()
        let contentType: String
        
        switch fileExtension {
        case "mov":
            contentType = "video/quicktime"
        case "mp4":
            contentType = "video/mp4"
        case "m4v":
            contentType = "video/x-m4v"
        default:
            contentType = "video/quicktime"
        }
        
        let boundary = UUID().uuidString
        var request = URLRequest(url: videoUploadURL)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(contentType)\r\n\r\n".data(using: .utf8)!)
        body.append(videoData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        
        // 如果提供了进度回调，使用自定义 session
        if let progressHandler = progressHandler {
            let delegate = UploadDelegate()
            let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
            
            delegate.progressHandler = { progress, bytesSent, totalBytes, elapsed in
                let uploadedSize = self.formatBytes(bytesSent)
                let totalSize = self.formatBytes(totalBytes)
                let elapsedTime = self.formatTimeInterval(elapsed)
                
                var speed = ""
                var estimatedTime = ""
                if elapsed > 0 {
                    let speedValue = Double(bytesSent) / elapsed
                    speed = "\(self.formatBytes(Int64(speedValue)))/s"
                    
                    let remainingBytes = totalBytes - bytesSent
                    let remainingTime = Double(remainingBytes) / speedValue
                    estimatedTime = self.formatTimeInterval(remainingTime)
                }
                
                progressHandler(progress, speed, uploadedSize, totalSize, estimatedTime, elapsedTime)
            }
            
            let (responseData, response) = try await session.upload(for: request, from: body)
            session.finishTasksAndInvalidate()
            
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                throw URLError(.badServerResponse)
            }
        } else {
            let (responseData, response) = try await URLSession.shared.upload(for: request, from: body)
            
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                throw URLError(.badServerResponse)
            }
        }
        
        print("✅ 上传视频成功: \(filename)")
    }
    
    // 上传单个 Live Photo（图片 + 视频）
    private func uploadSingleLivePhoto(imageData: Data, videoURL: URL, fileName: String = "livephoto") async throws {
        guard let videoData = try? Data(contentsOf: videoURL) else {
            throw URLError(.cannotLoadFromNetwork)
        }
        
        print("📤 上传 Live Photo: 图片=\(imageData.count)字节, 视频=\(videoData.count)字节, 文件名: \(fileName)")
        
        // 生成图片和视频的文件名
        let baseFileName = (fileName as NSString).deletingPathExtension
        let imageFileName = "\(baseFileName).heic"
        let videoFileName = "\(baseFileName).mov"
        
        let boundary = UUID().uuidString
        var request = URLRequest(url: livePhotoUploadURL)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        
        var body = Data()
        
        // 添加图片部分
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"image\"; filename=\"\(imageFileName)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: image/heic\r\n\r\n".data(using: .utf8)!)
        body.append(imageData)
        body.append("\r\n".data(using: .utf8)!)
        
        // 添加视频部分
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"video\"; filename=\"\(videoFileName)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: video/quicktime\r\n\r\n".data(using: .utf8)!)
        body.append(videoData)
        body.append("\r\n".data(using: .utf8)!)
        
        // 添加 Live Photo 标记
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"type\"\r\n\r\n".data(using: .utf8)!)
        body.append("livephoto\r\n".data(using: .utf8)!)
        
        // 添加结束边界
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        
        let (responseData, response) = try await URLSession.shared.upload(for: request, from: body)
        
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw URLError(.badServerResponse)
        }
        
        print("✅ Live Photo 上传成功: \(fileName)")
    }
    
    // 异步上传图片函数
    private func uploadImage(imageData: Data) async {
        let boundary = UUID().uuidString
        var request = URLRequest(url: serverURL)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        
        var body = Data()
        
        // 添加 multipart/form-data 的头部
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"image.jpg\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        
        // 添加图片数据
        body.append(imageData)
        body.append("\r\n".data(using: .utf8)!)
        
        // 添加结束边界
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        
        // 注意：使用 upload(for:from:) 时不要设置 request.httpBody
        // 数据通过 from: 参数传递
        
        do {
            let (data, response) = try await URLSession.shared.upload(for: request, from: body)
            
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                let error = String(data: data, encoding: .utf8) ?? "未知错误"
                throw URLError(.badServerResponse, userInfo: ["message": error])
            }
            
            // 解析服务器响应
            let responseString = String(data: data, encoding: .utf8) ?? "无法解析响应"
            print("上传成功，服务器响应: \(responseString)")
            uploadStatus = "上传成功！"
        } catch {
            print("上传失败: \(error.localizedDescription)")
            uploadStatus = "上传失败: \(error.localizedDescription)"
        }
    }
    
    // 上传 Live Photo 的视频部分（动图）
    private func uploadLivePhotoVideo() async {
        guard let videoURL = livePhotoVideoURL else {
            uploadStatus = "❌ 没有可用的视频文件"
            return
        }
        
        // 读取视频文件数据
        guard let videoData = try? Data(contentsOf: videoURL) else {
            uploadStatus = "❌ 无法读取视频文件"
            return
        }
        
        print("📤 准备上传视频，大小: \(videoData.count) 字节")
        
        let boundary = UUID().uuidString
        var request = URLRequest(url: videoUploadURL)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        
        var body = Data()
        
        // 添加 multipart/form-data 的头部
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"livephoto.mov\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: video/quicktime\r\n\r\n".data(using: .utf8)!)
        
        // 添加视频数据
        body.append(videoData)
        body.append("\r\n".data(using: .utf8)!)
        
        // 添加结束边界
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        
        // 注意：使用 upload(for:from:) 时不要设置 request.httpBody
        // 数据通过 from: 参数传递
        
        do {
            let (data, response) = try await URLSession.shared.upload(for: request, from: body)
            
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                let error = String(data: data, encoding: .utf8) ?? "未知错误"
                throw URLError(.badServerResponse, userInfo: ["message": error])
            }
            
            // 解析服务器响应
            let responseString = String(data: data, encoding: .utf8) ?? "无法解析响应"
            print("✅ 视频上传成功，服务器响应: \(responseString)")
            uploadStatus = "✅ 动图上传成功！"
        } catch {
            print("❌ 视频上传失败: \(error.localizedDescription)")
            uploadStatus = "❌ 动图上传失败: \(error.localizedDescription)"
        }
    }
    
    // 上传完整的 Live Photo（图片 + 视频）
    private func uploadCompleteLivePhoto() async {
        guard let imageData = self.imageData,
              let videoURL = self.livePhotoVideoURL else {
            uploadStatus = "❌ 缺少必要的文件"
            return
        }
        
        // 读取视频文件数据
        guard let videoData = try? Data(contentsOf: videoURL) else {
            uploadStatus = "❌ 无法读取视频文件"
            return
        }
        
        print("📤 准备上传完整Live Photo")
        print("   图片大小: \(imageData.count) 字节")
        print("   视频大小: \(videoData.count) 字节")
        
        let boundary = UUID().uuidString
        var request = URLRequest(url: livePhotoUploadURL)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        
        var body = Data()
        
        // 添加图片部分
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"image\"; filename=\"livephoto.heic\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: image/heic\r\n\r\n".data(using: .utf8)!)
        body.append(imageData)
        body.append("\r\n".data(using: .utf8)!)
        
        // 添加视频部分
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"video\"; filename=\"livephoto.mov\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: video/quicktime\r\n\r\n".data(using: .utf8)!)
        body.append(videoData)
        body.append("\r\n".data(using: .utf8)!)
        
        // 添加 Live Photo 标记
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"type\"\r\n\r\n".data(using: .utf8)!)
        body.append("livephoto\r\n".data(using: .utf8)!)
        
        // 添加结束边界
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        
        // 注意：使用 upload(for:from:) 时不要设置 request.httpBody
        // 数据通过 from: 参数传递
        
        do {
            let (data, response) = try await URLSession.shared.upload(for: request, from: body)
            
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                let error = String(data: data, encoding: .utf8) ?? "未知错误"
                throw URLError(.badServerResponse, userInfo: ["message": error])
            }
            
            // 解析服务器响应
            let responseString = String(data: data, encoding: .utf8) ?? "无法解析响应"
            print("✅ 完整Live Photo上传成功，服务器响应: \(responseString)")
            uploadStatus = "✅ 完整Live Photo上传成功！"
        } catch {
            print("❌ Live Photo上传失败: \(error.localizedDescription)")
            uploadStatus = "❌ Live Photo上传失败: \(error.localizedDescription)"
        }
    }
    
    // 格式化字节大小
    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
    
    // 格式化时间间隔
    private func formatTimeInterval(_ interval: TimeInterval) -> String {
        let hours = Int(interval) / 3600
        let minutes = Int(interval) / 60 % 60
        let seconds = Int(interval) % 60
        
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        } else if minutes > 0 {
            return String(format: "%d:%02d", minutes, seconds)
        } else {
            return String(format: "%ds", seconds)
        }
    }
    
    // 上传视频
    private func uploadVideo() async {
        guard let videoURL = self.videoURL else {
            uploadStatus = "❌ 没有可用的视频文件"
            return
        }
        
        // 读取视频文件数据
        guard let videoData = try? Data(contentsOf: videoURL) else {
            uploadStatus = "❌ 无法读取视频文件"
            return
        }
        
        print("📤 准备上传视频")
        print("   视频大小: \(videoData.count) 字节")
        print("   视频时长: \(String(format: "%.1f", videoDuration))秒")
        
        // 获取视频文件扩展名
        let fileExtension = videoURL.pathExtension.lowercased()
        let contentType: String
        let filename: String
        
        switch fileExtension {
        case "mov":
            contentType = "video/quicktime"
            filename = "video.mov"
        case "mp4":
            contentType = "video/mp4"
            filename = "video.mp4"
        case "m4v":
            contentType = "video/x-m4v"
            filename = "video.m4v"
        default:
            contentType = "video/quicktime"
            filename = "video.\(fileExtension)"
        }
        
        let boundary = UUID().uuidString
        var request = URLRequest(url: videoUploadURL)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        
        var body = Data()
        
        // 添加 multipart/form-data 的头部
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(contentType)\r\n\r\n".data(using: .utf8)!)
        
        // 添加视频数据
        body.append(videoData)
        body.append("\r\n".data(using: .utf8)!)
        
        // 添加结束边界
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        
        // 创建带进度跟踪的 URLSession
        let delegate = UploadDelegate()
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        
        // 重置进度状态
        uploadProgress = 0
        uploadSpeed = ""
        uploadedSize = ""
        totalSize = formatBytes(Int64(body.count))
        estimatedTimeRemaining = ""
        elapsedTime = ""
        
        // 设置进度回调
        delegate.progressHandler = { progress, bytesSent, totalBytes, elapsed in
            self.uploadProgress = progress
            self.uploadedSize = self.formatBytes(bytesSent)
            self.totalSize = self.formatBytes(totalBytes)
            self.elapsedTime = self.formatTimeInterval(elapsed)
            
            // 计算上传速度
            if elapsed > 0 {
                let speed = Double(bytesSent) / elapsed
                self.uploadSpeed = "\(self.formatBytes(Int64(speed)))/s"
                
                // 计算预计剩余时间
                let remainingBytes = totalBytes - bytesSent
                let remainingTime = Double(remainingBytes) / speed
                self.estimatedTimeRemaining = self.formatTimeInterval(remainingTime)
            }
        }
        
        do {
            let (data, response) = try await session.upload(for: request, from: body)
            
            // 上传完成，清理进度
            uploadProgress = 1.0
            
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                let error = String(data: data, encoding: .utf8) ?? "未知错误"
                throw URLError(.badServerResponse, userInfo: ["message": error])
            }
            
            // 解析服务器响应
            let responseString = String(data: data, encoding: .utf8) ?? "无法解析响应"
            print("✅ 视频上传成功，服务器响应: \(responseString)")
            uploadStatus = "✅ 视频上传成功！"
            
            // 2秒后隐藏进度条
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                self.uploadProgress = 0
            }
        } catch {
            print("❌ 视频上传失败: \(error.localizedDescription)")
            uploadStatus = "❌ 视频上传失败: \(error.localizedDescription)"
            uploadProgress = 0
        }
        
        session.finishTasksAndInvalidate()
    }
}

#Preview {
    ContentView()
}

// MARK: - LivePhotoView
// 使用 UIViewRepresentable 包装 PHLivePhotoView 以在 SwiftUI 中显示 Live Photo
struct LivePhotoView: UIViewRepresentable {
    let livePhoto: PHLivePhoto
    
    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.livePhoto = livePhoto
        view.startPlayback(with: .hint) // 自动播放提示动画
        return view
    }
    
    func updateUIView(_ uiView: PHLivePhotoView, context: Context) {
        uiView.livePhoto = livePhoto
    }
}

// MARK: - VideoPlayerView
// 使用 AVPlayer 播放视频
struct VideoPlayerView: UIViewControllerRepresentable {
    let url: URL
    
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        let player = AVPlayer(url: url)
        controller.player = player
        controller.showsPlaybackControls = true
        
        // 自动循环播放
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem,
            queue: .main
        ) { _ in
            player.seek(to: .zero)
            player.play()
        }
        
        return controller
    }
    
    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        // 不需要更新
    }
}

// MARK: - VideoTransferable
// 用于从 PhotosPicker 加载视频
struct VideoTransferable: Transferable {
    let url: URL
    
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            // 将接收到的文件复制到临时目录
            let fileName = received.file.lastPathComponent
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("video_\(UUID().uuidString)_\(fileName)")
            
            try FileManager.default.copyItem(at: received.file, to: tempURL)
            return Self(url: tempURL)
        }
    }
}

// MARK: - MediaItemRow
// 显示单个媒体项的行视图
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
            Label("上传成功", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundColor(.green)
            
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
