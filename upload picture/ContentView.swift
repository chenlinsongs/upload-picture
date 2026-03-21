import SwiftUI
import PhotosUI // 导入 PhotosUI 框架
import Photos // 导入 Photos 框架用于处理 Live Photo
import AVFoundation // 导入 AVFoundation 用于处理视频
import AVKit // 导入 AVKit 用于视频播放
import SystemConfiguration // 用于获取网络信息
import Combine // 导入 Combine 框架以支持 ObservableObject
import ImageIO // 用于读取和保留EXIF数据

// MARK: - 上传暂停控制器（线程安全）
class UploadPauseController: ObservableObject {
    @Published var isPaused: Bool = false
    
    func pause() {
        isPaused = true
    }
    
    func resume() {
        isPaused = false
    }
}

// MARK: - 已提取到独立模块的类
// ServerInfo → Models/ServerInfo.swift
// MediaItem → Models/MediaItem.swift
// LoadingFileInfo → Models/LoadingFileInfo.swift
// MediaMetadata → Models/MediaMetadata.swift
// VideoMetadataHelper → Utilities/VideoMetadataHelper.swift
// EXIFHelper → Utilities/EXIFHelper.swift
// ThumbnailCache → Utilities/ThumbnailCache.swift
// AsyncSemaphore → Utilities/AsyncSemaphore.swift
// UploadDelegate → Utilities/UploadDelegate.swift


// MARK: - ✅ 已提取：ServerDiscoveryManager → Services/ServerDiscoveryService.swift (原第21-599行)


// MARK: - ✅ 已提取：ThumbnailCache → Utilities/ThumbnailCache.swift
// MARK: - ✅ 已提取：MediaMetadata → Models/MediaMetadata.swift
// MARK: - ✅ 已提取：AsyncSemaphore → Utilities/AsyncSemaphore.swift


// MARK: - ✅ 已提取：VideoMetadataHelper → Utilities/VideoMetadataHelper.swift (第605-1038行)
// MARK: - ✅ 已提取：EXIFHelper → Utilities/EXIFHelper.swift (第1040-1392行)
// MARK: - ✅ 已提取：LivePhotoCompleteMetadata → Models/MediaMetadata.swift (第1394-1398行)
// MARK: - ✅ 已提取：UploadDelegate → Utilities/UploadDelegate.swift (第1400-1417行)

// MARK: - 流式上传 MultipartForm 输入流（支持元数据）

// MARK: - ✅ 已提取：MultipartFormInputStream → Utilities/MultipartFormInputStream.swift (原第612-848行)
// MARK: - ✅ 已提取：ImageMultipartInputStream → Utilities/ImageMultipartInputStream.swift (原第850-1072行)
// MARK: - ✅ 已提取：LivePhotoMultipartInputStream → Utilities/LivePhotoMultipartInputStream.swift (原第1074-1384行)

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
    @State private var selectedAsset: PHAsset?  // 🔑 保存当前选中的 PHAsset
    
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
    @State private var isUploading: Bool = false
    @State private var showCustomPicker: Bool = false
    @State private var uploadedCount: Int = 0
    @State private var totalCount: Int = 0
    @State private var successCount: Int = 0
    @State private var existingCount: Int = 0
    @State private var failedCount: Int = 0
    @State private var expectedMediaCount: Int = 0  // 记录期望加载的数量（支持两种选择方式）
    @State private var isPaused: Bool = false  // 🔥 是否暂停上传
    @State private var uploadTask: Task<Void, Never>?  // 🔥 上传任务引用
    @State private var showUploadingList: Bool = false  // 🔥 显示正在上传的列表
    @State private var showPendingList: Bool = false  // 🔥 显示未上传的列表
    @State private var showCompletedList: Bool = false  // 🔥 显示已上传的列表
    @State private var showClearConfirmation: Bool = false  // 🔥 显示清空确认对话框
    @StateObject private var pauseController = UploadPauseController()  // 🔥 暂停控制器（线程安全）
    
    // 🔥 文件存在性缓存（避免重复检查）
    @State private var fileExistsCache: [String: Bool] = [:]
    
    // 📊 正在加载的文件监控（用于内存调试）
    @State private var loadingFiles: [String: LoadingFileInfo] = [:]  // key: fileName, value: 文件信息
    @State private var loadingFilesSnapshot: [LoadingFileInfo] = []  // UI 快照，定期更新以减少刷新
    @State private var lastUIUpdateTime: Date = Date()  // 上次 UI 更新时间
    
    // 加载状态
    @State private var isLoadingMedia: Bool = false
    @State private var loadingProgress: String = ""
    
    // 并发控制
    @State private var maxConcurrentUploads: Int = 5  // 最大并发上传数，可调整（激进优化：降低到3以防止内存溢出）
    
    // 🔑 缓存优化的图片管理器（比 PHImageManager.default() 更快）
    private let cachingImageManager = PHCachingImageManager()
    
    // 🔥 内存警告监听（已移除 init，改用 onAppear）
    
    // 服务器发现相关状态
    @StateObject private var serverDiscovery = ServerDiscoveryManager()
    @State private var selectedServer: ServerInfo?
    @State private var showServerSelection: Bool = false
    @State private var shouldStartUpload: Bool = false
    @State private var showFolderSelection: Bool = false  // 🔥 新增：显示文件夹选择
    @State private var showToast: Bool = false
    @State private var toastMessage: String = ""
    @State private var showSettings: Bool = false
    
    // 服务器配置 - 可手动指定或通过服务器发现自动获取
    @State private var serverHost = ""  // 不再硬编码默认IP，避免网络切换后仍使用旧IP
    @State private var serverPort = "50000"  // 默认端口
    
    // 🔥 上传设置
    @ObservedObject private var uploadSettings = UploadSettings.shared
    
    // 服务器上传接口URL（自动使用上面配置的IP和端口，并附加 folder 参数）
    private var serverURL: URL {
        guard !serverHost.isEmpty else {
            return URL(string: "http://localhost:50000/image/upload")!
        }
        return buildUploadURL(endpoint: "/image/upload")
    }
    private var livePhotoUploadURL: URL {
        guard !serverHost.isEmpty else {
            return URL(string: "http://localhost:50000/image/upload-livephoto")!
        }
        return buildUploadURL(endpoint: "/image/upload-livephoto")
    }
    private var videoUploadURL: URL {
        guard !serverHost.isEmpty else {
            return URL(string: "http://localhost:50000/image/upload-video")!
        }
        return buildUploadURL(endpoint: "/image/upload-video")
    }
    
    /// 🔥 构建带有 folder 参数的上传 URL
    private func buildUploadURL(endpoint: String) -> URL {
        var urlString = "http://\(serverHost):\(serverPort)\(endpoint)"
        
        // 如果设置了上传文件夹，添加 folder 参数
        let folder = uploadSettings.uploadFolder
        if !folder.isEmpty {
            let encodedFolder = folder.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? folder
            urlString += "?folder=\(encodedFolder)"
        }
        
        return URL(string: urlString) ?? URL(string: "http://\(serverHost):\(serverPort)\(endpoint)")!
    }
    private var checkFileExistsURL: URL {
        guard !serverHost.isEmpty else {
            return URL(string: "http://localhost:50000/image/check-exists")!
        }
        return URL(string: "http://\(serverHost):\(serverPort)/image/check-exists")!
    }
    
    // 检查服务器是否已配置
    private var isServerConfigured: Bool {
        !serverHost.isEmpty && !serverPort.isEmpty
    }
    
    // 🆕 Tab选择状态
    @State private var selectedTab: Int = 0
    
    // 🆕 浏览功能专用的服务器选择状态
    @State private var showBrowserServerSelection: Bool = false
    
    var body: some View {
        TabView(selection: $selectedTab) {
            // Tab 1: 上传功能
            uploadTab
                .tabItem {
                    Label("上传", systemImage: "square.and.arrow.up")
                }
                .tag(0)
            
            // Tab 2: 浏览功能
            browserTab
                .tabItem {
                    Label("浏览", systemImage: "photo.on.rectangle")
                }
                .tag(1)
        }
        .onAppear {
            restoreLastServer()
        }
    }
    
    /// 启动时恢复上次使用的服务器
    private func restoreLastServer() {
        guard selectedServer == nil, let lastServer = UploadSettings.shared.lastServerInfo else { return }
        serverHost = lastServer.ipAddress
        serverPort = lastServer.port
        print("🔄 已恢复上次使用的服务器: \(lastServer.displayName)")
    }
    
    // MARK: - 上传Tab
    private var uploadTab: some View {
        NavigationStack {
            VStack {
                batchUploadView
            }
            .padding()
            .navigationTitle("照片上传")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: {
                        showSettings = true
                    }) {
                        Image(systemName: "gearshape")
                            .imageScale(.large)
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            // 🔥 监听内存警告
            handleMemoryWarning()
        }
        .sheet(isPresented: $showServerSelection) {
            ServerSelectionView(
                serverDiscovery: serverDiscovery,
                selectedServer: $selectedServer,
                serverHost: $serverHost,
                serverPort: $serverPort,
                isPresented: $showServerSelection,
                shouldStartUpload: $showFolderSelection,  // 🔥 选择服务器后触发文件夹选择
                showToast: $showToast,
                toastMessage: $toastMessage
            )
        }
        // 🔥 新增：文件夹选择 Sheet
        .sheet(isPresented: $showFolderSelection) {
            UploadFolderSelectionView(
                serverHost: serverHost,
                serverPort: serverPort,
                onFolderSelected: { folderPath, folderName in
                    // 保存选择的文件夹
                    UploadSettings.shared.setUploadFolder(path: folderPath, name: folderName)
                    // 显示 toast 提示
                    toastMessage = "开始上传到 \(folderName)"
                    showToast = true
                    // 开始上传
                    shouldStartUpload = true
                },
                onCancel: {
                    // 用户取消，不上传
                    print("用户取消了文件夹选择")
                }
            )
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(
                maxConcurrentUploads: $maxConcurrentUploads,
                isPresented: $showSettings
            )
        }
        .onChange(of: shouldStartUpload) { newValue in
            if newValue {
                // 服务器选择完成，开始上传
                shouldStartUpload = false  // 重置标志
                Task {
                    await batchUpload()
                }
            }
        }
        .overlay(
            // Toast 提示
            VStack {
                if showToast {
                    VStack(spacing: 8) {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.title2)
                            Text(toastMessage)
                                .font(.body)
                                .fontWeight(.medium)
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(Color.green.opacity(0.9))
                        .cornerRadius(12)
                        .shadow(radius: 10)
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onAppear {
                        // 2秒后自动隐藏
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                            withAnimation {
                                showToast = false
                            }
                        }
                    }
                    .padding(.top, 50)
                }
                Spacer()
            }
            .animation(.spring(), value: showToast)
        )
    }
    
    
    // MARK: - 批量上传视图
    var batchUploadView: some View {
        VStack {
            // 选择按钮（上传中且列表不为空时禁用）
            HStack(spacing: 12) {
                PhotosPicker(selection: $selectedPhotoItems,
                            maxSelectionCount: 5000,  // 设置一个很大的数值（iOS 某些版本 nil 可能不生效）
                            matching: .any(of: [.images, .livePhotos, .videos]), photoLibrary: .shared()) {
                    HStack {
                        Image(systemName: "photo.on.rectangle.angled")
                        Text("选择照片")
                    }
                    .font(.headline)
                    .foregroundColor(.white)
                    .padding()
                    .background(isUploading && !mediaItems.isEmpty ? Color.gray : Color.blue)
                    .cornerRadius(10)
                }
                .disabled(isUploading && !mediaItems.isEmpty)  // 🔥 上传中且有项目时禁用
                .onChange(of: selectedPhotoItems) {
                    // 重置上传状态，确保可以看到新选择的图片列表
                    isUploading = false
                    uploadedCount = 0
                    totalCount = 0
                    successCount = 0
                    existingCount = 0
                    failedCount = 0
                    
                    Task {
                        await loadBatchMedia()
                    }
                }
                
                Button(action: {
                    showCustomPicker = true
                }) {
                    HStack {
                        Image(systemName: "checkmark.circle.fill")
                        Text("全选照片")
                    }
                    .font(.headline)
                    .foregroundColor(.white)
                    .padding()
                    .background(isUploading && !mediaItems.isEmpty ? Color.gray : Color.blue)
                    .cornerRadius(10)
                }
                .disabled(isUploading && !mediaItems.isEmpty)  // 🔥 上传中且有项目时禁用
            }
            .sheet(isPresented: $showCustomPicker) {
                CustomMediaPicker { selectedAssets in
                    // 重置上传状态，确保可以看到新选择的图片列表
                    isUploading = false
                    uploadedCount = 0
                    totalCount = 0
                    successCount = 0
                    existingCount = 0
                    failedCount = 0
                    
                    Task {
                        await loadAssetsDirectly(selectedAssets)
                    }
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
            if !mediaItems.isEmpty && !isLoadingMedia {
                VStack(spacing: 4) {
                    Text("已加载 \(mediaItems.count) 个文件")
                        .font(.headline)
                    
                    // 只有在期望数量不为0且不匹配时才显示警告
                    if expectedMediaCount > 0 && expectedMediaCount != mediaItems.count {
                        Text("⚠️ 加载不完整：期望 \(expectedMediaCount) 个，实际 \(mediaItems.count) 个")
                            .font(.caption)
                            .foregroundColor(.red)
                        
                        Button("重新加载") {
                            Task {
                                // 根据选择方式重新加载
                                if !selectedPhotoItems.isEmpty {
                                    await loadBatchMedia()
                                }
                            }
                        }
                        .font(.caption)
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.top)
                
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(mediaItems.indices, id: \.self) { index in
                                MediaItemRow(item: mediaItems[index], index: index) {
                                    mediaItems.remove(at: index)
                                }
                                .id(mediaItems[index].id)  // 🔥 添加 ID 用于滚动定位
                            }
                        }
                        .padding()
                    }
                    .frame(maxHeight: 400)
                    // 🔥 响应滚动到上传中的第一个项目
                    .onChange(of: showUploadingList) { _, shouldScroll in
                        if shouldScroll {
                            showUploadingList = false
                            if let firstUploading = mediaItems.first(where: { $0.uploadStatus == .uploading }) {
                                withAnimation {
                                    scrollProxy.scrollTo(firstUploading.id, anchor: .top)
                                }
                            }
                        }
                    }
                    // 🔥 响应滚动到待上传的第一个项目
                    .onChange(of: showPendingList) { _, shouldScroll in
                        if shouldScroll {
                            showPendingList = false
                            if let firstPending = mediaItems.first(where: { $0.uploadStatus == .pending }) {
                                withAnimation {
                                    scrollProxy.scrollTo(firstPending.id, anchor: .top)
                                }
                            }
                        }
                    }
                    // 🔥 响应滚动到已上传的第一个项目
                    .onChange(of: showCompletedList) { _, shouldScroll in
                        if shouldScroll {
                            showCompletedList = false
                            if let firstCompleted = mediaItems.first(where: { $0.uploadStatus == .success }) {
                                withAnimation {
                                    scrollProxy.scrollTo(firstCompleted.id, anchor: .top)
                                }
                            }
                        }
                    }
                }
                

                
                // 批量上传按钮（紧凑布局）
                VStack(spacing: 6) {
                    if isUploading {
                        VStack(spacing: 6) {
                            // 🔥 控制栏：已上传 | 上传中 | 暂停/播放 | 待上传 | 清空（图标+文字，无数字）
                            HStack(spacing: 0) {
                                // 已上传（点击滚动到第一个已上传的项目）
                                Button(action: { showCompletedList = true }) {
                                    VStack(spacing: 2) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.title3)
                                            .foregroundColor(.green)
                                        Text("已上传")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                
                                // 上传中（点击滚动到第一个正在上传的项目）
                                Button(action: { showUploadingList = true }) {
                                    VStack(spacing: 2) {
                                        Image(systemName: "arrow.up.circle.fill")
                                            .font(.title3)
                                            .foregroundColor(.blue)
                                        Text("上传中")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                
                                // 暂停/播放按钮
                                Button(action: { isPaused ? resumeUpload() : pauseUpload() }) {
                                    Image(systemName: isPaused ? "play.circle.fill" : "pause.circle.fill")
                                        .font(.system(size: 36))
                                        .foregroundColor(isPaused ? .green : .orange)
                                }
                                .frame(maxWidth: .infinity)
                                
                                // 待上传（点击滚动到第一个待上传的项目）
                                Button(action: { showPendingList = true }) {
                                    VStack(spacing: 2) {
                                        Image(systemName: "clock.circle.fill")
                                            .font(.title3)
                                            .foregroundColor(.gray)
                                        Text("待上传")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                
                                // 🔥 清空列表按钮（仅暂停时可用）
                                Button(action: { showClearConfirmation = true }) {
                                    VStack(spacing: 2) {
                                        Image(systemName: "trash.circle.fill")
                                            .font(.title3)
                                            .foregroundColor(isPaused ? .red : .gray.opacity(0.4))
                                        Text("清空")
                                            .font(.caption2)
                                            .foregroundColor(isPaused ? .red : .gray.opacity(0.4))
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .disabled(!isPaused)  // 只有暂停时才能点击
                            }
                            .padding(.vertical, 4)
                            // 🔥 清空确认对话框
                            .alert("确认清空", isPresented: $showClearConfirmation) {
                                Button("取消", role: .cancel) { }
                                Button("清空", role: .destructive) {
                                    clearUploadList()
                                }
                            } message: {
                                Text("清空后将移除所有待上传的图片，已上传成功的记录也会清除。确定要清空吗？")
                            }
                            
                            // 进度条
                            ProgressView(value: Double(uploadedCount), total: Double(totalCount))
                                .progressViewStyle(.linear)
                            
                            // 进度文字 + 统计信息（一行，有文字说明）
                            HStack(spacing: 0) {
                                Text("\(uploadedCount)/\(totalCount)")
                                    .font(.caption)
                                    .fontWeight(.medium)
                                
                                if isPaused {
                                    Text(" (已暂停)")
                                        .font(.caption2)
                                        .foregroundColor(.orange)
                                }
                                
                                Spacer()
                                
                                HStack(spacing: 10) {
                                    Text("上传:\(successCount)")
                                        .font(.caption2)
                                        .foregroundColor(.green)
                                    
                                    Text("已存在:\(existingCount)")
                                        .font(.caption2)
                                        .foregroundColor(.blue)
                                    
                                    if failedCount > 0 {
                                        Text("失败:\(failedCount)")
                                            .font(.caption2)
                                            .foregroundColor(.red)
                                    }
                                }
                            }
                            
                            // 📊 加载信息（固定高度，避免闪烁）
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.down.circle.fill")
                                    .foregroundColor(.orange)
                                    .font(.system(size: 10))
                                Text(loadingFilesSnapshot.isEmpty ? "等待加载..." : "正在加载(\(loadingFilesSnapshot.count)个)")
                                    .font(.caption2)
                                    .foregroundColor(.orange)
                                
                                Spacer()
                                
                                Text("内存:\(getCurrentMemoryUsage())")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            
                            // 🔥 文件列表：固定高度区域，避免布局抖动
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    if loadingFilesSnapshot.isEmpty {
                                        Text("处理中...")
                                            .font(.caption2)
                                            .foregroundColor(.gray.opacity(0.5))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(Color.gray.opacity(0.05))
                                            .cornerRadius(4)
                                    } else {
                                        ForEach(loadingFilesSnapshot.prefix(5), id: \.fileName) { info in
                                            HStack(spacing: 4) {
                                                Image(systemName: info.fileType == "视频" ? "video.fill" : (info.fileType == "图片" ? "photo.fill" : "livephoto"))
                                                    .font(.system(size: 9))
                                                    .foregroundColor(.orange)
                                                
                                                Text(String(info.fileName.prefix(10)))
                                                    .font(.caption2)
                                                    .lineLimit(1)
                                            }
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 4)
                                            .background(Color.orange.opacity(0.08))
                                            .cornerRadius(4)
                                        }
                                        
                                        if loadingFilesSnapshot.count > 5 {
                                            Text("+\(loadingFilesSnapshot.count - 5)")
                                                .font(.caption2)
                                                .foregroundColor(.orange)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 4)
                                        }
                                    }
                                }
                            }
                            .frame(height: 24)
                        }
                        .padding(10)
                        .background(Color.blue.opacity(0.05))
                        .cornerRadius(8)
                        // 🔥 不再使用 Sheet，改为滚动到列表中对应的项目
                    } else {
                        // 上传完成后显示总结
                        if uploadedCount > 0 && uploadedCount == totalCount {
                            VStack(spacing: 12) {
                                HStack {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.title)
                                        .foregroundColor(.green)
                                    Text("上传完成")
                                        .font(.title3)
                                        .fontWeight(.bold)
                                        .foregroundColor(.primary)
                                }
                                
                                VStack(spacing: 8) {
                                    HStack {
                                        Text("总处理:")
                                            .font(.subheadline)
                                            .foregroundColor(.secondary)
                                        Spacer()
                                        Text("\(totalCount) 个文件")
                                            .font(.subheadline)
                                            .fontWeight(.semibold)
                                    }
                                    
                                    Divider()
                                    
                                    HStack {
                                        HStack(spacing: 4) {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.caption)
                                                .foregroundColor(.green)
                                            Text("新上传:")
                                                .font(.subheadline)
                                        }
                                        Spacer()
                                        Text("\(successCount)")
                                            .font(.subheadline)
                                            .fontWeight(.semibold)
                                            .foregroundColor(.green)
                                    }
                                    
                                    HStack {
                                        HStack(spacing: 4) {
                                            Image(systemName: "checkmark.circle")
                                                .font(.caption)
                                                .foregroundColor(.blue)
                                            Text("已存在:")
                                                .font(.subheadline)
                                        }
                                        Spacer()
                                        Text("\(existingCount)")
                                            .font(.subheadline)
                                            .fontWeight(.semibold)
                                            .foregroundColor(.blue)
                                    }
                                    
                                    if failedCount > 0 {
                                        HStack {
                                            HStack(spacing: 4) {
                                                Image(systemName: "xmark.circle.fill")
                                                    .font(.caption)
                                                    .foregroundColor(.red)
                                                Text("失败:")
                                                    .font(.subheadline)
                                            }
                                            Spacer()
                                            Text("\(failedCount)")
                                                .font(.subheadline)
                                                .fontWeight(.semibold)
                                                .foregroundColor(.red)
                                        }
                                    }
                                    
                                    Divider()
                                    
                                    HStack {
                                        Text("总成功:")
                                            .font(.headline)
                                            .foregroundColor(.primary)
                                        Spacer()
                                        Text("\(successCount + existingCount)")
                                            .font(.headline)
                                            .fontWeight(.bold)
                                            .foregroundColor(.green)
                                    }
                                }
                                .padding(.horizontal, 12)
                            }
                            .padding()
                            .background(Color.green.opacity(0.08))
                            .cornerRadius(12)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.green.opacity(0.3), lineWidth: 1)
                            )
                        }
                        
                        Button(action: {
                            // 始终弹出服务器选择页面，让用户选择重新扫描或使用旧服务器
                            showServerSelection = true
                        }) {
                            HStack {
                                Image(systemName: "icloud.and.arrow.up")
                                Text("开始批量上传")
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
                            expectedMediaCount = 0  // 重置期望数量
                            // 🔥 清空缓存以释放内存
                            ThumbnailCache.shared.clearCache()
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
        
        // 🔑 保存当前选中的 PHAsset，用于后续元数据提取
        await MainActor.run {
            self.selectedAsset = asset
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
        let imageManager = cachingImageManager  // 🔑 使用缓存管理器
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
        self.selectedAsset = nil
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
    
    // 批量加载媒体（延迟加载优化版本 - 只加载缩略图 - 并发优化）
    private func loadBatchMedia() async {
        // 设置加载状态
        isLoadingMedia = true
        mediaItems.removeAll()
        
        let totalCount = selectedPhotoItems.count
        expectedMediaCount = totalCount  // 设置期望加载的数量
        let startTime = Date()  // 🔥 性能监控
        print("📦 开始快速并发加载（仅缩略图），共选择 \(totalCount) 个文件")
        
        // 🚀 使用 TaskGroup 实现并发加载（更简洁的实现，类似另一个项目）
        let loadedItems = await withTaskGroup(of: MediaItem?.self) { group in
            // 为每个文件创建并发任务（不使用 enumerated）
            for photoItem in selectedPhotoItems {
                group.addTask {
                    await self.loadMediaThumbnailConcurrent(photoItem: photoItem)
                }
            }
            
            // 收集结果并更新进度
            var results: [MediaItem] = []
            var loadedCount = 0
            
            for await case let item? in group {
                results.append(item)
                loadedCount += 1
                
                // 更新UI进度
                await MainActor.run {
                    self.loadingProgress = "正在加载 \(loadedCount)/\(totalCount)"
                }
                
                print("✅ 已加载 \(loadedCount)/\(totalCount)")
            }
            
            return results
        }
        
        // 更新媒体项列表（按照原始顺序或者其他排序方式）
        mediaItems = loadedItems
        
        // 完成加载，更新UI状态
        isLoadingMedia = false
        loadingProgress = ""
        
        // 🔥 性能统计
        let elapsedTime = Date().timeIntervalSince(startTime)
        let averageTime = totalCount > 0 ? elapsedTime / Double(totalCount) : 0
        
        print("📦 快速并发加载完成，共 \(mediaItems.count) 个文件（仅缩略图，上传时才加载完整数据）")
        print("⚡️ 性能统计：")
        print("   - 实际耗时: \(String(format: "%.2f", elapsedTime))秒")
        print("   - 平均每个: \(String(format: "%.3f", averageTime))秒")
        print("   - 并发优势: 使用并发加载替代顺序加载")
        
        // 计算缓存命中率
        if totalCount > 0 {
            let cacheHitCount = mediaItems.filter { $0.thumbnail != nil }.count
            let cacheHitRate = Double(cacheHitCount) / Double(totalCount) * 100
            print("   - 缓存命中率: \(String(format: "%.1f", cacheHitRate))%")
        }
    }
    
    // 从自定义选择器直接加载PHAsset数组
    private func loadAssetsDirectly(_ assets: [PHAsset]) async {
        // 设置加载状态
        isLoadingMedia = true
        mediaItems.removeAll()
        selectedPhotoItems.removeAll()
        
        let totalCount = assets.count
        expectedMediaCount = totalCount  // 设置期望加载的数量
        let startTime = Date()
        print("📦 从自定义选择器加载，共选择 \(totalCount) 个文件")
        
        // 使用 TaskGroup 实现并发加载
        let loadedItems = await withTaskGroup(of: MediaItem?.self) { group in
            for asset in assets {
                group.addTask {
                    let fileName = self.getFileNameFromAsset(asset)
                    return await self.loadMediaFromAssetFast(asset: asset, photoItem: nil, fileName: fileName)
                }
            }
            
            // 收集结果并更新进度
            var results: [MediaItem] = []
            var loadedCount = 0
            
            for await case let item? in group {
                results.append(item)
                loadedCount += 1
                
                // 更新UI进度
                await MainActor.run {
                    self.loadingProgress = "正在加载 \(loadedCount)/\(totalCount)"
                }
                
                print("✅ 已加载 \(loadedCount)/\(totalCount)")
            }
            
            return results
        }
        
        // 更新媒体项列表
        mediaItems = loadedItems
        
        // 完成加载，更新UI状态
        isLoadingMedia = false
        loadingProgress = ""
        
        // 性能统计
        let elapsedTime = Date().timeIntervalSince(startTime)
        let averageTime = totalCount > 0 ? elapsedTime / Double(totalCount) : 0
        
        print("📦 自定义选择器加载完成，共 \(mediaItems.count) 个文件")
        print("⚡️ 性能统计：")
        print("   - 实际耗时: \(String(format: "%.2f", elapsedTime))秒")
        print("   - 平均每个: \(String(format: "%.3f", averageTime))秒")
    }
    
    // 从PHAsset获取文件名
    private func getFileNameFromAsset(_ asset: PHAsset) -> String {
        let resources = PHAssetResource.assetResources(for: asset)
        return resources.first?.originalFilename ?? "未知文件.jpg"
    }
    
    // 快速加载单个媒体的缩略图和元数据（并发版本 - 简化版）
    private func loadMediaThumbnailConcurrent(photoItem: PhotosPickerItem) async -> MediaItem? {
        let fileName = getFileName(from: photoItem)
        
        // 🔥 使用优化的 getPHAsset 方法（会触发 itemIdentifier 的可用性）
//        let asset = await getPHAssetFromPickerItem(from: photoItem)
//    
//        if let asset = asset {
//            print("✅ 成功获取 PHAsset: \(fileName)")
//            return await loadMediaFromAssetFast(asset: asset, photoItem: photoItem, fileName: fileName)
//        } else {
//            // 降级：使用占位符（延迟到上传时加载）
//            print("⚠️ 无法获取 PHAsset，使用占位符: \(fileName)")
//            return loadMediaFallbackSync(photoItem: photoItem, fileName: fileName)
//        }
        guard let asset = await getPHAsset(from: photoItem) else { return nil }
        return await loadMediaFromAssetFast(asset: asset, photoItem: photoItem, fileName: fileName)
    }
    
    private func getPHAsset(from pickerItem: PhotosPickerItem) async -> PHAsset? {
        return await withCheckedContinuation { continuation in
            // 修复：正确处理可选类型的 itemIdentifier
            if let localIdentifier = pickerItem.itemIdentifier, !localIdentifier.isEmpty {
                print("✅ itemIdentifier已经存在: \(localIdentifier)")
                let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
                continuation.resume(returning: fetchResult.firstObject)
            } else {
                Task {
                    print("🔄 触发 itemIdentifier 加载...")
                    // 尝试加载少量数据来触发 itemIdentifier 的可用性
                    let _ = try? await pickerItem.loadTransferable(type: Data.self)
                    
                    // 修复：再次检查 itemIdentifier
                    if let localIdentifier = pickerItem.itemIdentifier, !localIdentifier.isEmpty {
                        print("✅ 触发后成功获取 itemIdentifier: \(localIdentifier)")
                        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
                        continuation.resume(returning: fetchResult.firstObject)
                    } else {
                        print("❌ 触发后仍无法获取 itemIdentifier")
                        continuation.resume(returning: nil)
                    }
                }
            }
        }
    }
    
    // 🔥 关键修复：从 PhotosPickerItem 获取 PHAsset（会触发 itemIdentifier）
    private func getPHAssetFromPickerItem(from pickerItem: PhotosPickerItem) async -> PHAsset? {
        return await withCheckedContinuation { continuation in
            // 修复：正确处理可选类型的 itemIdentifier
            if let localIdentifier = pickerItem.itemIdentifier, !localIdentifier.isEmpty {
                print("✅ itemIdentifier已经存在: \(localIdentifier)")
                let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
                continuation.resume(returning: fetchResult.firstObject)
            } else {
                Task {
                    print("🔄 触发 itemIdentifier 加载...")
                    // 尝试加载少量数据来触发 itemIdentifier 的可用性
                    let _ = try? await pickerItem.loadTransferable(type: Data.self)
                    
                    // 修复：再次检查 itemIdentifier
                    if let localIdentifier = pickerItem.itemIdentifier, !localIdentifier.isEmpty {
                        print("✅ 触发后成功获取 itemIdentifier: \(localIdentifier)")
                        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
                        continuation.resume(returning: fetchResult.firstObject)
                    } else {
                        print("❌ 触发后仍无法获取 itemIdentifier")
                        continuation.resume(returning: nil)
                    }
                }
            }
        }
    }
    
    // 保留原始方法用于兼容（已废弃，建议使用并发版本）
    private func loadMediaThumbnail(photoItem: PhotosPickerItem, index: Int) async {
        // 获取文件名
        let fileName = getFileName(from: photoItem)
        
        // 🔥 使用优化的 getPHAsset 方法
        let asset = await getPHAssetFromPickerItem(from: photoItem)
        
        // 根据 asset 类型判断媒体类型
        if let asset = asset {
            await loadMediaFromAsset(asset: asset, photoItem: photoItem, fileName: fileName)
        } else {
            // 降级：使用占位符（延迟到上传时加载）
            print("⚠️ 使用占位符方案: \(fileName)")
            await loadMediaFallback(photoItem: photoItem, fileName: fileName)
        }
    }
    
    // 从 PHAsset 快速加载元数据和缩略图（优化版本 - 使用缓存和统一元数据提取）
    private func loadMediaFromAssetFast(asset: PHAsset, photoItem: PhotosPickerItem?, fileName: String) async -> MediaItem? {
        // 🔑 使用缓存优化的图片管理器
        let imageManager = cachingImageManager
        
        // 🔥 统一提取元数据
        let metadata = MediaMetadata.extract(from: asset, fileName: fileName)
        print("📊 元数据: \(metadata.formattedFileSize), \(metadata.pixelWidth)×\(metadata.pixelHeight)")
        
        // 🔥 关键修复：先检查缓存
        let cachedThumbnail: Image?
        if let cachedImage = ThumbnailCache.shared.thumbnail(for: asset.localIdentifier) {
            cachedThumbnail = Image(uiImage: cachedImage)
            print("⚡️ 命中缓存: \(fileName)")
        } else {
            cachedThumbnail = nil
        }
        
        // 判断媒体类型
        if metadata.mediaType == .video {
            // 视频：加载缩略图和时长
            print("🎬 检测到视频: \(fileName), 时长: \(metadata.formattedDuration ?? "未知")")
            
            // 如果没有缓存，请求系统缓存的真实缩略图（极快）
            let thumbnail: Image?
            if let cached = cachedThumbnail {
                thumbnail = cached
            } else {
                thumbnail = await withCheckedContinuation { (continuation: CheckedContinuation<Image?, Never>) in
                    let options = PHImageRequestOptions()
                    options.deliveryMode = .fastFormat  // 🔑 快速模式：使用系统已有的缩略图
                    options.resizeMode = .fast  // 🔑 快速缩放
                    options.isSynchronous = false  // 🔑 异步模式，不阻塞
                    options.isNetworkAccessAllowed = true  // 🔥 允许从 iCloud 下载
                    
                    // 🔑 使用小尺寸缩略图（激进优化：100x100）
                    imageManager.requestImage(
                        for: asset,
                        targetSize: CGSize(width: 100, height: 100),
                        contentMode: .aspectFill,
                        options: options
                    ) { image, info in
                        if let image = image {
                            // 🔥 保存到缓存
                            ThumbnailCache.shared.setThumbnail(image, for: asset.localIdentifier)
                            continuation.resume(returning: Image(uiImage: image))
                        } else {
                            continuation.resume(returning: nil)
                        }
                    }
                }
            }
            
            return MediaItem(
                type: .video,
                thumbnail: thumbnail,
                url: nil,  // 不加载完整 URL
                duration: metadata.duration,
                fileName: metadata.fileName,
                creationDate: metadata.creationDate,  // 🔑 保存原始创建时间
                photoPickerItem: photoItem,
                asset: asset,
                isDataLoaded: false  // 标记未加载完整数据
            )
            
        } else if metadata.isLivePhoto {
            // Live Photo：加载缩略图
            print("📸 检测到 Live Photo: \(fileName)")
            
            // 如果没有缓存，请求系统缓存的真实缩略图
            let thumbnail: Image?
            if let cached = cachedThumbnail {
                thumbnail = cached
            } else {
                thumbnail = await withCheckedContinuation { (continuation: CheckedContinuation<Image?, Never>) in
                    let options = PHImageRequestOptions()
                    options.deliveryMode = .fastFormat
                    options.resizeMode = .fast
                    options.isSynchronous = false
                    options.isNetworkAccessAllowed = true  // 🔥 允许从 iCloud 下载
                    
                    imageManager.requestImage(
                        for: asset,
                        targetSize: CGSize(width: 100, height: 100),
                        contentMode: .aspectFill,
                        options: options
                    ) { image, info in
                        if let image = image {
                            // 🔥 保存到缓存
                            ThumbnailCache.shared.setThumbnail(image, for: asset.localIdentifier)
                            continuation.resume(returning: Image(uiImage: image))
                        } else {
                            continuation.resume(returning: nil)
                        }
                    }
                }
            }
            
            return MediaItem(
                type: .livePhoto,
                thumbnail: thumbnail,
                fileName: metadata.fileName,
                creationDate: metadata.creationDate,  // 🔑 保存原始创建时间
                livePhotoImageData: nil,
                livePhotoVideoURL: nil,
                photoPickerItem: photoItem,
                asset: asset,
                isDataLoaded: false
            )
            
        } else {
            // 普通图片：加载缩略图
            print("🖼️ 检测到普通图片: \(fileName), 尺寸: \(metadata.pixelWidth)×\(metadata.pixelHeight)")
            
            // 如果没有缓存，请求系统缓存的真实缩略图
            let thumbnail: Image?
            if let cached = cachedThumbnail {
                thumbnail = cached
            } else {
                thumbnail = await withCheckedContinuation { (continuation: CheckedContinuation<Image?, Never>) in
                    let options = PHImageRequestOptions()
                    options.deliveryMode = .fastFormat
                    options.resizeMode = .fast
                    options.isSynchronous = false
                    options.isNetworkAccessAllowed = true  // 🔥 允许从 iCloud 下载
                    
                    imageManager.requestImage(
                        for: asset,
                        targetSize: CGSize(width: 100, height: 100),
                        contentMode: .aspectFill,
                        options: options
                    ) { image, info in
                        if let image = image {
                            // 🔥 保存到缓存
                            ThumbnailCache.shared.setThumbnail(image, for: asset.localIdentifier)
                            continuation.resume(returning: Image(uiImage: image))
                        } else {
                            continuation.resume(returning: nil)
                        }
                    }
                }
            }
            
            return MediaItem(
                type: .image,
                thumbnail: thumbnail,
                data: nil,
                fileName: metadata.fileName,
                creationDate: metadata.creationDate,  // 🔑 保存原始创建时间
                photoPickerItem: photoItem,
                asset: asset,
                isDataLoaded: false
            )
        }
    }
    
    // 快速获取缩略图（统一方法，减少重复代码）
    private func requestThumbnail(for asset: PHAsset, cached: Image?) async -> Image? {
        // 如果有缓存，直接返回
        if let cached = cached {
            return cached
        }
        
        // 请求系统缓存的缩略图
        return await withCheckedContinuation { (continuation: CheckedContinuation<Image?, Never>) in
            let options = PHImageRequestOptions()
            options.deliveryMode = .fastFormat
            options.resizeMode = .fast
            options.isSynchronous = false
            options.isNetworkAccessAllowed = true
            
            cachingImageManager.requestImage(
                for: asset,
                targetSize: CGSize(width: 100, height: 100),
                contentMode: .aspectFill,
                options: options
            ) { image, info in
                if let image = image {
                    ThumbnailCache.shared.setThumbnail(image, for: asset.localIdentifier)
                    continuation.resume(returning: Image(uiImage: image))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
    
    // 保留原始方法用于兼容（已废弃）
    private func loadMediaFromAsset(asset: PHAsset, photoItem: PhotosPickerItem, fileName: String) async {
        // 🔑 使用缓存优化的图片管理器
        let imageManager = cachingImageManager
        
        // 判断媒体类型
        if asset.mediaType == .video {
            // 视频：加载缩略图和时长
            print("🎬 检测到视频: \(fileName)")
            
            let duration = asset.duration
            
            // 请求系统缓存的真实缩略图（极快）
            let thumbnail = await withCheckedContinuation { (continuation: CheckedContinuation<Image?, Never>) in
                let options = PHImageRequestOptions()
                options.deliveryMode = .fastFormat  // 🔑 快速模式：使用系统已有的缩略图
                options.resizeMode = .fast  // 🔑 快速缩放
                options.isSynchronous = false  // 🔑 异步模式，不阻塞
                options.isNetworkAccessAllowed = false  // 🔑 不从 iCloud 下载
                
                // 🔑 使用 PHImageManagerMaximumSize 的缩略图版本
                imageManager.requestImage(
                    for: asset,
                    targetSize: CGSize(width: 100, height: 100),  // 小尺寸缩略图
                    contentMode: .aspectFill,
                    options: options
                ) { image, info in
                    // 只在获得图片时才 resume
                    if let image = image {
                        continuation.resume(returning: Image(uiImage: image))
                    } else if let info = info,
                              let cancelled = info[PHImageCancelledKey] as? Bool,
                              cancelled {
                        continuation.resume(returning: nil)
                    } else if let info = info,
                              let error = info[PHImageErrorKey] as? Error {
                        print("⚠️ 缩略图加载错误: \(error.localizedDescription)")
                        continuation.resume(returning: nil)
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
            
            let item = MediaItem(
                type: .video,
                thumbnail: thumbnail,
                url: nil,  // 不加载完整 URL
                duration: duration,
                fileName: fileName,
                photoPickerItem: photoItem,
                asset: asset,
                isDataLoaded: false  // 标记未加载完整数据
            )
            mediaItems.append(item)
            print("✅ 视频缩略图加载完成: \(duration)秒, 文件名: \(fileName)")
            
        } else if asset.mediaSubtypes.contains(.photoLive) {
            // Live Photo：加载缩略图
            print("📸 检测到 Live Photo: \(fileName)")
            
            // 请求系统缓存的真实缩略图
            let thumbnail = await withCheckedContinuation { (continuation: CheckedContinuation<Image?, Never>) in
                let options = PHImageRequestOptions()
                options.deliveryMode = .fastFormat  // 快速模式
                options.resizeMode = .fast
                options.isSynchronous = false  // 异步模式
                options.isNetworkAccessAllowed = false  // 不从 iCloud 下载
                
                imageManager.requestImage(
                    for: asset,
                    targetSize: CGSize(width: 100, height: 100),
                    contentMode: .aspectFill,
                    options: options
                ) { image, info in
                    if let image = image {
                        continuation.resume(returning: Image(uiImage: image))
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
            
            let item = MediaItem(
                type: .livePhoto,
                thumbnail: thumbnail,
                fileName: fileName,
                livePhotoImageData: nil,  // 不加载完整数据
                livePhotoVideoURL: nil,   // 不加载完整数据
                photoPickerItem: photoItem,
                asset: asset,
                isDataLoaded: false  // 标记未加载完整数据
            )
            mediaItems.append(item)
            print("✅ Live Photo 缩略图加载完成, 文件名: \(fileName)")
            
        } else {
            // 普通图片：加载缩略图
            print("🖼️ 检测到普通图片: \(fileName)")
            
            // 请求系统缓存的真实缩略图
            let thumbnail = await withCheckedContinuation { (continuation: CheckedContinuation<Image?, Never>) in
                let options = PHImageRequestOptions()
                options.deliveryMode = .fastFormat  // 快速模式
                options.resizeMode = .fast
                options.isSynchronous = false  // 异步模式
                options.isNetworkAccessAllowed = false  // 不从 iCloud 下载
                
                imageManager.requestImage(
                    for: asset,
                    targetSize: CGSize(width: 100, height: 100),
                    contentMode: .aspectFill,
                    options: options
                ) { image, info in
                    if let image = image {
                        continuation.resume(returning: Image(uiImage: image))
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
            
            let item = MediaItem(
                type: .image,
                thumbnail: thumbnail,
                data: nil,  // 不加载完整数据
                fileName: fileName,
                photoPickerItem: photoItem,
                asset: asset,
                isDataLoaded: false  // 标记未加载完整数据
            )
            mediaItems.append(item)
            print("✅ 图片缩略图加载完成, 文件名: \(fileName)")
        }
    }
    
    
    // 降级方案：无法获取 asset 时的加载方法（异步版本 - 保留兼容）
    private func loadMediaFallback(photoItem: PhotosPickerItem, fileName: String) async {
        print("⚠️ 无法获取 PHAsset，使用占位符（延迟到上传时加载）")
        
        // 🔑 关键：不加载任何数据，只保存引用
        // 使用系统默认图标作为占位符
        let placeholderImage = Image(systemName: "photo")
        
        let item = MediaItem(
            type: .image,  // 默认作为图片，上传时会判断实际类型
            thumbnail: placeholderImage,
            data: nil,
            fileName: fileName,
            photoPickerItem: photoItem,
            isDataLoaded: false
        )
        mediaItems.append(item)
        print("✅ 使用占位符完成, 文件名: \(fileName)")
    }
    
    // 延迟加载完整数据（在上传时调用）
    private func loadFullData(for item: inout MediaItem) async throws {
        // 如果已经加载过，直接返回
        guard !item.isDataLoaded else {
            print("📋 数据已加载，跳过: \(item.fileName)")
            return
        }
        
        // 🔍 获取文件大小（用于监控）
        var fileSize: Int64 = 0
        if let asset = item.asset {
            fileSize = await getAssetFileSize(asset: asset)
        }
        
        // 📊 记录开始加载（用于内存监控）
        let fileType = item.type == .image ? "图片" : (item.type == .video ? "视频" : "Live Photo")
        let fileName = item.fileName  // 复制到局部变量，避免在闭包中捕获 inout 参数
        let loadingInfo = LoadingFileInfo(
            fileName: fileName,
            fileSize: fileSize,
            fileType: fileType,
            startTime: Date()
        )
        
        // 记录到监控列表
        await MainActor.run {
            loadingFiles[fileName] = loadingInfo
            updateLoadingFilesSnapshot(force: true)  // 强制立即更新 UI
        }
        
        // 打印到控制台
        print("📥 开始加载完整数据: \(fileName) - 大小: \(loadingInfo.formattedSize)")
        printLoadingStatus()
        
        // 确保无论成功或失败都清理（延迟一点确保UI能看到）
        defer {
            Task { @MainActor in
                // 延迟 0.3 秒再清理，确保用户能看到 UI
                try? await Task.sleep(nanoseconds: 300_000_000)  // 0.3 秒
                self.loadingFiles.removeValue(forKey: fileName)
                self.updateLoadingFilesSnapshot(force: true)
                print("✅ 完成/取消加载: \(fileName)")
            }
        }
        
        // 🔥 视频文件大小限制检查（防止内存溢出）
        if item.type == .video {
            let maxVideoSize: Int64 = 5 * 1024 * 1024 * 1024  //
            
            // 检查文件大小
            if fileSize > maxVideoSize {
                let sizeInGB = Double(fileSize) / (1024.0 * 1024.0 * 1024.0)
                let errorMsg = String(format: "视频文件过大(%.2fGB)，超过0.5GB限制，跳过上传", sizeInGB)
                print("⚠️ \(errorMsg): \(fileName)")
                throw NSError(domain: "FileSizeError", code: -2, userInfo: [NSLocalizedDescriptionKey: errorMsg])
            }
        }
        
        switch item.type {
        case .image:
            // 加载完整图片数据
            // 🔥 优先使用PHAsset方式，因为它能保留完整的EXIF数据
            if let asset = item.asset {
                // 方案1：从 PHAsset 加载（优先，保留EXIF）
                print("📥 从 PHAsset 加载图片数据（保留EXIF）: \(item.fileName)")
                let imageData = await loadImageDataWithEXIF(from: asset)
                if let imageData = imageData {
                    item.data = imageData
                    item.isDataLoaded = true
                    
                    // 验证EXIF数据
                    if EXIFHelper.hasEXIFData(in: imageData) {
                        print("✅ 图片完整数据加载成功（从 PHAsset，包含EXIF）: \(imageData.count) 字节")
                        EXIFHelper.printEXIFInfo(from: imageData)
                    } else {
                        print("⚠️ 图片完整数据加载成功（从 PHAsset）: \(imageData.count) 字节，但不包含EXIF数据")
                    }
                } else {
                    throw NSError(domain: "LoadError", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法从 PHAsset 加载图片数据"])
                }
            } else if let photoItem = item.photoPickerItem {
                // 方案2：降级到 PhotoPickerItem（可能丢失EXIF）
                print("⚠️ 从 PhotoPickerItem 加载（可能丢失EXIF）")
                if let data = try? await photoItem.loadTransferable(type: Data.self) {
                    item.data = data
                    item.isDataLoaded = true
                    
                    // 验证EXIF数据
                    if EXIFHelper.hasEXIFData(in: data) {
                        print("✅ 图片完整数据加载成功（从 PhotoPickerItem，包含EXIF）: \(data.count) 字节")
                        EXIFHelper.printEXIFInfo(from: data)
                    } else {
                        print("⚠️ 图片完整数据加载成功（从 PhotoPickerItem）: \(data.count) 字节，但不包含EXIF数据")
                    }
                } else {
                    throw NSError(domain: "LoadError", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法加载图片数据"])
                }
            } else {
                throw NSError(domain: "LoadError", code: -1, userInfo: [NSLocalizedDescriptionKey: "缺少 PhotoPickerItem 或 PHAsset"])
            }
            
        case .video:
            // 视频已经有 URL，无需重新加载
            if item.url != nil {
                item.isDataLoaded = true
                print("✅ 视频 URL 已存在，无需加载")
            } else if let photoItem = item.photoPickerItem {
                // 方案1：从 PhotoPickerItem 加载
                if let movie = try? await photoItem.loadTransferable(type: VideoTransferable.self) {
                    item.url = movie.url
                    item.isDataLoaded = true
                    print("✅ 视频 URL 加载成功（从 PhotoPickerItem）")
                } else {
                    throw NSError(domain: "LoadError", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法加载视频数据"])
                }
            } else if let asset = item.asset {
                // 方案2：从 PHAsset 加载（用于自定义选择器）
                print("📥 从 PHAsset 加载视频 URL: \(item.fileName)")
                let videoURL = await loadVideoURL(from: asset)
                if let videoURL = videoURL {
                    item.url = videoURL
                    item.isDataLoaded = true
                    print("✅ 视频 URL 加载成功（从 PHAsset）")
                } else {
                    throw NSError(domain: "LoadError", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法从 PHAsset 加载视频 URL"])
                }
            } else {
                throw NSError(domain: "LoadError", code: -1, userInfo: [NSLocalizedDescriptionKey: "缺少 PhotoPickerItem 或 PHAsset"])
            }
            
        case .livePhoto:
            // 加载 Live Photo 的图片和视频资源
            if let asset = item.asset {
                // 使用 PHAsset 提取完整资源
                await extractFullLivePhotoResources(asset: asset, item: &item)
                item.isDataLoaded = true
                print("✅ Live Photo 完整数据加载成功")
            } else if let photoItem = item.photoPickerItem {
                // 降级方案：从 PhotoPickerItem 提取
                if let livePhoto = try? await photoItem.loadTransferable(type: PHLivePhoto.self) {
                    await extractFullLivePhotoResourcesFromPHLivePhoto(livePhoto: livePhoto, item: &item)
                    item.isDataLoaded = true
                    print("✅ Live Photo 完整数据加载成功（降级方案）")
                } else {
                    throw NSError(domain: "LoadError", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法加载 Live Photo 数据"])
                }
            }
        }
    }
    
    // 📊 更新加载文件快照（节流：最多每0.5秒更新一次UI）
    private func updateLoadingFilesSnapshot(force: Bool = false) {
        let now = Date()
        let timeSinceLastUpdate = now.timeIntervalSince(lastUIUpdateTime)
        
        // 如果距离上次更新不到 0.5 秒，跳过更新（除非强制更新或列表为空）
        guard force || timeSinceLastUpdate > 0.5 || loadingFiles.isEmpty else {
            return
        }
        
        lastUIUpdateTime = now
        loadingFilesSnapshot = Array(loadingFiles.values.sorted { $0.startTime < $1.startTime })
    }
    
    // 📊 打印当前正在加载的文件状态（用于内存调试）- 仅控制台输出
    // 简化版：只打印关键信息，减少调用
    private func printLoadingStatus() {
        let count = loadingFiles.count
        if count > 0 {
            let memoryUsage = getCurrentMemoryUsage()
            print("📊 正在加载 \(count) 个文件 | 内存: \(memoryUsage)")
        }
    }
    
    // 获取当前内存使用情况（使用 phys_footprint 获取更准确的内存占用）
    private func getCurrentMemoryUsage() -> String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        
        let kerr: kern_return_t = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(
                    mach_task_self_,
                    task_flavor_t(TASK_VM_INFO),
                    $0,
                    &count
                )
            }
        }
        
        guard kerr == KERN_SUCCESS else {
            return "未知"
        }
        
        // 使用 phys_footprint 获取实际物理内存占用（更准确）
        let usedMemory = Double(info.phys_footprint) / (1024.0 * 1024.0)  // MB
        
        if usedMemory > 1024 {
            return String(format: "%.2f GB", usedMemory / 1024.0)
        } else {
            return String(format: "%.1f MB", usedMemory)
        }
    }
    
    // 获取PHAsset文件大小
    private func getAssetFileSize(asset: PHAsset) async -> Int64 {
        return await withCheckedContinuation { continuation in
            let resources = PHAssetResource.assetResources(for: asset)
            var totalSize: Int64 = 0
            
            for resource in resources {
                if let unsignedSize = resource.value(forKey: "fileSize") as? Int64 {
                    totalSize += unsignedSize
                }
            }
            
            continuation.resume(returning: totalSize)
        }
    }
    
    // 格式化文件大小
    private func formatFileSize(_ size: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: size)
    }
    
    // 从 PHAsset 加载图片数据（保留EXIF）
    private func loadImageDataWithEXIF(from asset: PHAsset) async -> Data? {
        return await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            options.isSynchronous = false
            // 🔑 关键：不进行任何格式转换，保留原始数据和EXIF
            options.resizeMode = .none
            options.isNetworkAccessAllowed = true
            
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, dataUTI, orientation, info in
                if let data = data {
                    print("✅ 成功获取图片数据（包含EXIF）: \(data.count) 字节")
                    if let uti = dataUTI {
                        print("   格式: \(uti)")
                    }
                    print("   方向: \(orientation.rawValue)")
                    
                    // 验证EXIF数据
                    if EXIFHelper.hasEXIFData(in: data) {
                        print("   ✅ 包含EXIF元数据")
                    } else {
                        print("   ⚠️ 不包含EXIF元数据")
                    }
                    
                    continuation.resume(returning: data)
                } else {
                    print("❌ 无法获取图片数据")
                    if let error = info?[PHImageErrorKey] as? Error {
                        print("   错误: \(error.localizedDescription)")
                    }
                    continuation.resume(returning: nil)
                }
            }
        }
    }
    
    // 从 PHAsset 加载图片数据（兼容旧方法）
    private func loadImageData(from asset: PHAsset) async -> Data? {
        return await loadImageDataWithEXIF(from: asset)
    }
    
    // 从 PHAsset 加载视频 URL（保留元数据）
    private func loadVideoURL(from asset: PHAsset) async -> URL? {
        return await withCheckedContinuation { continuation in
            let options = PHVideoRequestOptions()
            options.deliveryMode = .highQualityFormat  // 🔑 使用高质量格式保留元数据
            options.isNetworkAccessAllowed = true
            
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, info in
                if let urlAsset = avAsset as? AVURLAsset {
                    let videoURL = urlAsset.url
                    print("✅ 成功获取视频 URL: \(videoURL)")
                    
                    // 验证视频元数据
                    Task {
                        if await VideoMetadataHelper.hasMetadata(in: videoURL) {
                            print("   ✅ 视频包含元数据")
                            if await VideoMetadataHelper.hasCreationDate(in: videoURL) {
                                print("   ✅ 包含创建时间")
                            }
                        } else {
                            print("   ⚠️ 视频不包含元数据")
                        }
                    }
                    
                    continuation.resume(returning: videoURL)
                } else {
                    print("❌ 无法获取视频 URL")
                    continuation.resume(returning: nil)
                }
            }
        }
    }
    
    // 从 PHAsset 提取完整 Live Photo 资源
    private func extractFullLivePhotoResources(asset: PHAsset, item: inout MediaItem) async {
        let imageManager = cachingImageManager  // 🔑 使用缓存管理器
        
        // 提取图片资源（保留EXIF）
        let imageData = await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.isSynchronous = true
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            options.resizeMode = .none  // 🔑 不调整大小，保留原始数据和EXIF
            
            options.progressHandler = { progress, error, stop, info in
                DispatchQueue.main.async {
                    if progress > 0 && progress < 1 {
                        print("📥 从 iCloud 下载图片 \(Int(progress * 100))%")
                    }
                }
            }
            
            imageManager.requestImageDataAndOrientation(for: asset, options: options) { data, dataUTI, orientation, info in
                if let data = data {
                    // 验证EXIF数据
                    if EXIFHelper.hasEXIFData(in: data) {
                        print("✅ Live Photo图片包含EXIF数据")
                    } else {
                        print("⚠️ Live Photo图片不包含EXIF数据")
                    }
                }
                continuation.resume(returning: data)
            }
        }
        
        // 🔧 修复：使用 PHAssetResource 提取 Live Photo 的配对视频
        let resources = PHAssetResource.assetResources(for: asset)
        var videoURL: URL? = nil
        
        // 查找配对视频资源
        for resource in resources {
            if resource.type == .pairedVideo {
                print("🎬 找到 Live Photo 配对视频资源")
                let tempVideoURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("livephoto_video_\(UUID().uuidString).mov")
                
                let resourceOptions = PHAssetResourceRequestOptions()
                resourceOptions.isNetworkAccessAllowed = true
                resourceOptions.progressHandler = { progress in
                    DispatchQueue.main.async {
                        if progress > 0 && progress < 1 {
                            print("📥 从 iCloud 下载视频 \(Int(progress * 100))%")
                        }
                    }
                }
                
                videoURL = await withCheckedContinuation { continuation in
                    PHAssetResourceManager.default().writeData(for: resource, toFile: tempVideoURL, options: resourceOptions) { error in
                        if let error = error {
                            print("❌ 写入视频文件失败: \(error.localizedDescription)")
                            continuation.resume(returning: nil)
                        } else {
                            print("✅ 视频文件写入成功: \(tempVideoURL.path)")
                            continuation.resume(returning: tempVideoURL)
                        }
                    }
                }
                break
            }
        }
        
        item.livePhotoImageData = imageData
        item.livePhotoVideoURL = videoURL
        
        if let imageData = imageData {
            print("✅ Live Photo 图片提取成功")
            // 验证EXIF
            if EXIFHelper.hasEXIFData(in: imageData) {
                EXIFHelper.printEXIFInfo(from: imageData)
            }
        } else {
            print("⚠️ Live Photo 图片提取失败")
        }
        
        if let videoURL = videoURL {
            print("✅ Live Photo 视频提取成功")
            // 验证视频元数据
            if await VideoMetadataHelper.hasMetadata(in: videoURL) {
                await VideoMetadataHelper.printMetadata(from: videoURL)
            } else {
                print("⚠️ Live Photo 视频不包含元数据")
            }
        } else {
            print("⚠️ Live Photo 视频提取失败")
        }
    }
    
    // 从 PHLivePhoto 提取完整资源（降级方案）
    private func extractFullLivePhotoResourcesFromPHLivePhoto(livePhoto: PHLivePhoto, item: inout MediaItem) async {
        let resources = PHAssetResource.assetResources(for: livePhoto)
        
        for resource in resources {
            if resource.type == .photo && item.livePhotoImageData == nil {
                print("📸 提取 Live Photo 图片资源")
                let tempImageURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("livephoto_image_\(UUID().uuidString).heic")
                
                let resourceOptions = PHAssetResourceRequestOptions()
                resourceOptions.isNetworkAccessAllowed = true
                resourceOptions.progressHandler = { progress in
                    DispatchQueue.main.async {
                        if progress > 0 && progress < 1 {
                            print("📥 从 iCloud 下载 Live Photo 图片 \(Int(progress * 100))%")
                        }
                    }
                }
                
                let imageData: Data? = await withCheckedContinuation { continuation in
                    PHAssetResourceManager.default().writeData(for: resource, toFile: tempImageURL, options: resourceOptions) { error in
                        if error == nil, let data = try? Data(contentsOf: tempImageURL) {
                            continuation.resume(returning: data)
                        } else {
                            continuation.resume(returning: nil)
                        }
                        try? FileManager.default.removeItem(at: tempImageURL)
                    }
                }
                
                item.livePhotoImageData = imageData
                
            } else if resource.type == .pairedVideo && item.livePhotoVideoURL == nil {
                print("🎬 提取 Live Photo 视频资源")
                let tempVideoURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("livephoto_video_\(UUID().uuidString).mov")
                
                let resourceOptions = PHAssetResourceRequestOptions()
                resourceOptions.isNetworkAccessAllowed = true
                resourceOptions.progressHandler = { progress in
                    DispatchQueue.main.async {
                        if progress > 0 && progress < 1 {
                            print("📥 从 iCloud 下载 Live Photo 视频 \(Int(progress * 100))%")
                        }
                    }
                }
                
                let videoURL: URL? = await withCheckedContinuation { continuation in
                    PHAssetResourceManager.default().writeData(for: resource, toFile: tempVideoURL, options: resourceOptions) { error in
                        if error == nil {
                            continuation.resume(returning: tempVideoURL)
                        } else {
                            continuation.resume(returning: nil)
                        }
                    }
                }
                
                item.livePhotoVideoURL = videoURL
            }
        }
    }
    
    // MARK: - 暂停/恢复上传
    
    private func pauseUpload() {
        print("⏸️ 用户暂停上传")
        isPaused = true
        pauseController.pause()  // 🔥 设置线程安全的暂停标志
        uploadTask?.cancel()
        uploadTask = nil
        
        // 将正在上传的文件标记回待上传状态
        for index in mediaItems.indices {
            if mediaItems[index].uploadStatus == .uploading {
                mediaItems[index].uploadStatus = .pending
            }
        }
    }
    
    private func resumeUpload() {
        print("▶️ 用户恢复上传")
        isPaused = false
        pauseController.resume()  // 🔥 恢复线程安全的暂停标志
        
        // 将失败的文件重置为 pending
        for index in mediaItems.indices {
            let status = mediaItems[index].uploadStatus
            switch status {
            case .failed:
                mediaItems[index].uploadStatus = .pending
            default:
                break
            }
        }
        
        // 创建新的上传任务
        uploadTask = Task {
            await batchUpload()
        }
    }
    
    // 🔥 清空上传列表
    private func clearUploadList() {
        print("🗑️ 用户清空上传列表")
        
        // 重置所有状态
        mediaItems.removeAll()
        selectedPhotoItems.removeAll()
        isUploading = false
        isPaused = false
        pauseController.resume()
        uploadedCount = 0
        totalCount = 0
        successCount = 0
        existingCount = 0
        failedCount = 0
        expectedMediaCount = 0
        fileExistsCache.removeAll()
        loadingFiles.removeAll()
        loadingFilesSnapshot.removeAll()
        
        // 取消上传任务
        uploadTask?.cancel()
        uploadTask = nil
        
        print("✅ 上传列表已清空，可以重新选择照片")
    }
    
    // MARK: - 上传列表 Sheet 视图
    
    private var uploadingListSheet: some View {
        NavigationView {
            ScrollView {
                LazyVStack(spacing: 8) {
                    let uploadingItems = mediaItems.enumerated().filter { $0.element.uploadStatus == .uploading }
                    if uploadingItems.isEmpty {
                        Text("暂无正在上传的文件")
                            .foregroundColor(.secondary)
                            .padding(.top, 50)
                    } else {
                        ForEach(uploadingItems, id: \.offset) { index, item in
                            HStack(spacing: 12) {
                                // 缩略图
                                if let thumbnail = item.thumbnail {
                                    thumbnail
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 50, height: 50)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                } else {
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(Color.gray.opacity(0.2))
                                        .frame(width: 50, height: 50)
                                        .overlay(
                                            Image(systemName: item.type == .video ? "video.fill" : (item.type == .livePhoto ? "livephoto" : "photo.fill"))
                                                .foregroundColor(.gray)
                                        )
                                }
                                
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.fileName)
                                        .font(.subheadline)
                                        .lineLimit(1)
                                    
                                    ProgressView(value: item.uploadProgress)
                                        .progressViewStyle(.linear)
                                    
                                    Text("\(Int(item.uploadProgress * 100))%")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                
                                Spacer()
                                
                                ProgressView()
                                    .scaleEffect(0.7)
                            }
                            .padding(.horizontal)
                            .padding(.vertical, 6)
                            .background(Color.blue.opacity(0.05))
                            .cornerRadius(8)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("正在上传 (\(mediaItems.filter { $0.uploadStatus == .uploading }.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { showUploadingList = false }
                }
            }
        }
    }
    
    private var completedListSheet: some View {
        NavigationView {
            ScrollView {
                LazyVStack(spacing: 8) {
                    let completedItems = mediaItems.enumerated().filter { $0.element.uploadStatus == .success }
                    if completedItems.isEmpty {
                        Text("暂无已上传的文件")
                            .foregroundColor(.secondary)
                            .padding(.top, 50)
                    } else {
                        ForEach(completedItems, id: \.offset) { index, item in
                            HStack(spacing: 12) {
                                // 缩略图
                                if let thumbnail = item.thumbnail {
                                    thumbnail
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 50, height: 50)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                } else {
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(Color.gray.opacity(0.2))
                                        .frame(width: 50, height: 50)
                                        .overlay(
                                            Image(systemName: item.type == .video ? "video.fill" : (item.type == .livePhoto ? "livephoto" : "photo.fill"))
                                                .foregroundColor(.gray)
                                        )
                                }
                                
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.fileName)
                                        .font(.subheadline)
                                        .lineLimit(1)
                                    
                                    Text(item.successMessage ?? "上传成功")
                                        .font(.caption)
                                        .foregroundColor(item.successMessage == "文件已存在" ? .blue : .green)
                                }
                                
                                Spacer()
                                
                                Image(systemName: item.successMessage == "文件已存在" ? "checkmark.circle" : "checkmark.circle.fill")
                                    .foregroundColor(item.successMessage == "文件已存在" ? .blue : .green)
                            }
                            .padding(.horizontal)
                            .padding(.vertical, 6)
                            .background(Color.green.opacity(0.05))
                            .cornerRadius(8)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("已上传 (\(mediaItems.filter { $0.uploadStatus == .success }.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { showCompletedList = false }
                }
            }
        }
    }
    
    private var pendingListSheet: some View {
        NavigationView {
            ScrollView {
                LazyVStack(spacing: 8) {
                    let pendingItems = mediaItems.enumerated().filter { $0.element.uploadStatus == .pending }
                    if pendingItems.isEmpty {
                        Text("暂无待上传的文件")
                            .foregroundColor(.secondary)
                            .padding(.top, 50)
                    } else {
                        ForEach(pendingItems, id: \.offset) { index, item in
                            HStack(spacing: 12) {
                                // 缩略图
                                if let thumbnail = item.thumbnail {
                                    thumbnail
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 50, height: 50)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                } else {
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(Color.gray.opacity(0.2))
                                        .frame(width: 50, height: 50)
                                        .overlay(
                                            Image(systemName: item.type == .video ? "video.fill" : (item.type == .livePhoto ? "livephoto" : "photo.fill"))
                                                .foregroundColor(.gray)
                                        )
                                }
                                
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.fileName)
                                        .font(.subheadline)
                                        .lineLimit(1)
                                    
                                    Text(formatFileSize(item.fileSize))
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                
                                Spacer()
                                
                                Image(systemName: "clock")
                                    .foregroundColor(.secondary)
                            }
                            .padding(.horizontal)
                            .padding(.vertical, 6)
                            .background(Color.gray.opacity(0.05))
                            .cornerRadius(8)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("待上传 (\(mediaItems.filter { $0.uploadStatus == .pending }.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { showPendingList = false }
                }
            }
        }
    }
    
    // 批量上传（并发版本 + 延迟加载优化）
    private func batchUpload() async {
        isUploading = true
        totalCount = mediaItems.count
        
        // 🔥 从当前状态统计已完成的数量（支持恢复上传）
        let alreadySuccessful = mediaItems.filter { $0.uploadStatus == .success }
        let alreadyNewUploaded = alreadySuccessful.filter { $0.successMessage == "上传成功" }.count
        let alreadyExisting = alreadySuccessful.filter { $0.successMessage == "文件已存在" }.count
        let alreadyFailed = mediaItems.filter { 
            if case .failed = $0.uploadStatus { return true }
            return false
        }.count
        
        // 使用已有的计数（恢复上传时保留之前的进度）
        uploadedCount = alreadySuccessful.count + alreadyFailed
        successCount = alreadyNewUploaded
        existingCount = alreadyExisting
        failedCount = alreadyFailed
        
        print("📊 初始化计数：已完成 \(uploadedCount)/\(totalCount)，新上传 \(successCount)，已存在 \(existingCount)，失败 \(failedCount)")
        
        // 🔥 清空文件存在性缓存
        fileExistsCache.removeAll()
        
        print("🚀 开始批量上传，共 \(totalCount) 个文件，并发数: \(maxConcurrentUploads)")
        print("📡 当前服务器配置: \(serverHost):\(serverPort)")
        print("📡 图片上传URL: \(serverURL.absoluteString)")
        print("📡 视频上传URL: \(videoUploadURL.absoluteString)")
        print("📡 LivePhoto上传URL: \(livePhotoUploadURL.absoluteString)")
        print("📡 文件检查URL: \(checkFileExistsURL.absoluteString)")
        
        // 🔥 内存优化：上传前主动清理内存
        ThumbnailCache.shared.clearCache()
        cachingImageManager.stopCachingImagesForAllAssets()
        print("🧹 上传前清理内存")
        
        // 创建信号量控制并发数
        let semaphore = AsyncSemaphore(value: maxConcurrentUploads)
        
        // 🔥 捕获 pauseController 的引用（线程安全）
        let pauseCtrl = self.pauseController
        
        // 使用 TaskGroup 进行并发上传
        await withTaskGroup(of: (Int, Result<(uploaded: Bool, message: String), Error>).self) { group in
            // 为每个文件添加上传任务
            for index in mediaItems.indices {
                // 🔥 检查是否已暂停（使用线程安全的 pauseController）
                if Task.isCancelled || pauseCtrl.isPaused {
                    print("⏸️ 上传已暂停，跳过剩余 \(mediaItems.count - index) 个文件")
                    break
                }
                
                let item = mediaItems[index]
                
                // 🔥 跳过已成功上传的文件（恢复上传时使用）
                if item.uploadStatus == .success {
                    continue
                }
                
                group.addTask {
                    // 🔥 检查是否已暂停
                    if Task.isCancelled || pauseCtrl.isPaused {
                        return (index, .failure(NSError(domain: "Upload", code: -999, userInfo: [NSLocalizedDescriptionKey: "上传已暂停"])))
                    }
                    
                    // 等待信号量（控制并发数）
                    await semaphore.wait()
                    
                    // 🔥 再次检查是否已暂停
                    if Task.isCancelled || pauseCtrl.isPaused {
                        await semaphore.signal()
                        return (index, .failure(NSError(domain: "Upload", code: -999, userInfo: [NSLocalizedDescriptionKey: "上传已暂停"])))
                    }
                    
                    // 更新状态为上传中
                    await MainActor.run {
                        self.mediaItems[index].uploadStatus = .uploading
                        print("📤 开始上传第 \(index + 1) 个文件: \(item.type)")
                    }
                    
                    // 执行上传
                    let result: Result<(uploaded: Bool, message: String), Error>
                    do {
                        // 获取当前 item 的基本信息（文件名和类型）
                        let currentItem = await MainActor.run { self.mediaItems[index] }
                        
                        // 🔍 第一步：先检查文件是否已存在于服务器（无需加载完整数据）
                        let fileType: String
                        switch currentItem.type {
                        case .image:
                            fileType = "image"
                        case .video:
                            fileType = "video"
                        case .livePhoto:
                            fileType = "livephoto"
                        }
                        
                        let fileExists = try await self.checkFileExists(fileName: currentItem.fileName, fileType: fileType)
                        
                        if fileExists {
                            // 文件已存在，跳过上传（无需加载完整数据，节省时间和内存）
                            print("✅ 文件已存在，跳过上传和数据加载: \(currentItem.fileName)")
                            result = .success((uploaded: false, message: "文件已存在"))
                        } else {
                            // 🔧 第二步：文件不存在，才进行延迟加载完整数据
                            var updatableItem = currentItem
                            if !updatableItem.isDataLoaded {
                                print("⏳ 延迟加载: 文件未上传，开始加载 \(updatableItem.fileName) 的完整数据")
                                
                                // 🔥 不再释放缩略图，保留用于列表显示
                                // await MainActor.run {
                                //     self.mediaItems[index].thumbnail = nil
                                // }
                                
                                try await self.loadFullData(for: &updatableItem)
                                
                                // 更新到主数组 - Swift 6 并发安全修复
                                let loadedItem = updatableItem  // 创建常量避免捕获可变变量
                                await MainActor.run {
                                    self.mediaItems[index] = loadedItem
                                }
                                print("✅ 延迟加载: 完整数据加载完成")
                            }
                            
                            // 重新获取更新后的 item
                            let uploadItem = await MainActor.run { self.mediaItems[index] }
                            
                            // 第三步：执行上传
                            switch uploadItem.type {
                            case .image:
                                if let data = uploadItem.data {
                                    try await self.uploadSingleImage(data: data, fileName: uploadItem.fileName, asset: uploadItem.asset)
                                } else {
                                    throw NSError(domain: "UploadError", code: -1,
                                                userInfo: [NSLocalizedDescriptionKey: "图片数据为空"])
                                }
                                
                            case .video:
                                if let url = uploadItem.url {
                                    // 🔥 使用断点续传方式上传视频
                                    try await self.uploadSingleVideoResumable(url: url, fileName: uploadItem.fileName, creationDate: uploadItem.creationDate, asset: uploadItem.asset) { progress, speed, uploadedSize, totalSize, estimatedTime, elapsedTime in
                                        Task { @MainActor in
                                            self.mediaItems[index].uploadProgress = progress
                                            self.mediaItems[index].uploadSpeed = speed
                                            self.mediaItems[index].uploadedSize = uploadedSize
                                            self.mediaItems[index].totalSize = totalSize
                                            self.mediaItems[index].estimatedTimeRemaining = estimatedTime
                                            self.mediaItems[index].elapsedTime = elapsedTime
                                        }
                                    }
                                } else {
                                    throw NSError(domain: "UploadError", code: -1,
                                                userInfo: [NSLocalizedDescriptionKey: "视频 URL 为空"])
                                }
                                
                            case .livePhoto:
                                if let imageData = uploadItem.livePhotoImageData,
                                   let videoURL = uploadItem.livePhotoVideoURL {
                                    // Live Photo 的图片和视频都来自同一个 PHAsset
                                    try await self.uploadSingleLivePhoto(imageData: imageData, videoURL: videoURL, fileName: uploadItem.fileName, imageAsset: uploadItem.asset, videoAsset: uploadItem.asset) { progress, speed, uploadedSize, totalSize, estimatedTime, elapsedTime in
                                        Task { @MainActor in
                                            self.mediaItems[index].uploadProgress = progress
                                            self.mediaItems[index].uploadSpeed = speed
                                            self.mediaItems[index].uploadedSize = uploadedSize
                                            self.mediaItems[index].totalSize = totalSize
                                            self.mediaItems[index].estimatedTimeRemaining = estimatedTime
                                            self.mediaItems[index].elapsedTime = elapsedTime
                                        }
                                    }
                                } else {
                                    throw NSError(domain: "LivePhotoUpload", code: -1,
                                                userInfo: [NSLocalizedDescriptionKey: "Live Photo 数据不完整"])
                                }
                            }
                            result = .success((uploaded: true, message: "上传成功"))
                        }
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
                    case .success(let info):
                        self.mediaItems[index].uploadStatus = .success
                        self.mediaItems[index].uploadProgress = 1.0
                        
                        // 设置不同的成功消息
                        if info.uploaded {
                            self.mediaItems[index].successMessage = "上传成功"
                            self.successCount += 1
                            print("✅ 第 \(index + 1) 个文件上传成功")
                        } else {
                            self.mediaItems[index].successMessage = "文件已存在"
                            self.existingCount += 1
                            print("⏭️ 第 \(index + 1) 个文件已存在，已跳过")
                        }
                        
                        // 🔥 内存优化：立即释放已上传文件的数据
                        self.releaseUploadedFileData(at: index)
                        self.uploadedCount += 1
                        
                    case .failure(let error):
                        // 🔥 检查是否是暂停导致的，如果是则恢复为 pending 状态
                        let nsError = error as NSError
                        if nsError.code == -999 && nsError.domain == "Upload" {
                            self.mediaItems[index].uploadStatus = .pending
                            print("⏸️ 第 \(index + 1) 个文件因暂停而中断")
                        } else {
                            self.mediaItems[index].uploadStatus = .failed(error.localizedDescription)
                            self.mediaItems[index].uploadProgress = 0
                            self.failedCount += 1
                            self.uploadedCount += 1
                            print("❌ 第 \(index + 1) 个文件上传失败: \(error.localizedDescription)")
                        }
                    }
                    
                    let totalSuccess = self.successCount + self.existingCount
                    print("📊 进度: \(self.uploadedCount)/\(self.totalCount) (成功: \(totalSuccess), 失败: \(self.failedCount))")
                    
                    // 🔥 内存优化：每上传5个文件清理一次缓存（激进优化）
                    if self.uploadedCount % 5 == 0 {
                        ThumbnailCache.shared.clearCache()
                        self.cachingImageManager.stopCachingImagesForAllAssets()
                        print("🧹 已上传 \(self.uploadedCount) 个文件，清理缓存释放内存")
                    }
                }
            }
        }
        
        // 🔥 检查是否是暂停导致的结束
        if isPaused || pauseController.isPaused {
            print("⏸️ 上传已暂停，等待用户恢复")
            // 暂停时保持 isUploading = true，以便显示恢复按钮
            return
        }
        
        isUploading = false
        
        // 统计各种状态的文件数量
        let successItems = mediaItems.filter { $0.uploadStatus == .success }
        let newUploadedItems = successItems.filter { $0.successMessage == "上传成功" }
        let existingItems = successItems.filter { $0.successMessage == "文件已存在" }
        let failedItems = mediaItems.filter { 
            if case .failed(_) = $0.uploadStatus { return true }
            return false
        }
        
        print("🎉 批量上传完成！")
        print("   ✅ 总成功: \(successItems.count)/\(totalCount)")
        print("   📤 新上传: \(newUploadedItems.count)")
        print("   ⏭️ 已存在: \(existingItems.count)")
        if failedItems.count > 0 {
            print("   ❌ 失败: \(failedItems.count)")
        }
        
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
    
    // 🔥 内存优化：释放已上传文件的数据（保留缩略图用于列表显示）
    private func releaseUploadedFileData(at index: Int) {
        guard index < mediaItems.count else { return }
        
        // 🔥 保留缩略图 (thumbnail)，不要释放！
        // mediaItems[index].thumbnail = nil  // 已注释，保留缩略图
        
        // 释放图片数据（上传数据，不是缩略图）
        mediaItems[index].data = nil
        
        // 释放视频 URL（如果是临时文件）
        if let url = mediaItems[index].url, 
           url.path.contains(FileManager.default.temporaryDirectory.path) {
            try? FileManager.default.removeItem(at: url)
            mediaItems[index].url = nil
        }
        
        // 释放 Live Photo 数据
        mediaItems[index].livePhotoImageData = nil
        if let videoURL = mediaItems[index].livePhotoVideoURL,
           videoURL.path.contains(FileManager.default.temporaryDirectory.path) {
            try? FileManager.default.removeItem(at: videoURL)
            mediaItems[index].livePhotoVideoURL = nil
        }
        
        // 🔥 保留缩略图用于列表显示（不再激进释放）
        // mediaItems[index].thumbnail = nil
        
        // 释放 PhotoPickerItem 和 PHAsset 引用
        mediaItems[index].photoPickerItem = nil
        mediaItems[index].asset = nil
        
        print("🧹 释放第 \(index + 1) 个文件的上传数据（保留缩略图）")
    }
    
    // 🔥 处理内存警告
    private func handleMemoryWarning() {
        print("⚠️ 收到内存警告，开始释放内存...")
        
        // 1. 清空缩略图缓存
        ThumbnailCache.shared.clearCache()
        
        // 2. 清空 PHCachingImageManager 的缓存
        cachingImageManager.stopCachingImagesForAllAssets()
        
        // 3. 释放已上传成功的文件数据
        for (index, item) in mediaItems.enumerated() {
            if item.uploadStatus == .success {
                releaseUploadedFileData(at: index)
            }
        }
        
        print("✅ 内存警告处理完成")
    }
    
    // MARK: - 文件存在性检查
    
    // 检查文件是否已存在于服务器
    private func checkFileExists(fileName: String, fileType: String) async throws -> Bool {
        // 🔥 获取当前上传文件夹设置
        let folder = UploadSettings.shared.uploadFolder ?? ""
        
        // 🔥 先检查缓存，避免重复请求（缓存 key 包含文件夹）
        let cacheKey = "\(folder)_\(fileType)_\(fileName)"
        if let cached = fileExistsCache[cacheKey] {
            print("💾 使用缓存结果: \(fileName) - \(cached ? "已存在" : "不存在")")
            return cached
        }
        
        print("🔍 检查文件是否已存在: \(fileName), 类型: \(fileType), 文件夹: \(folder)")
        print("   检查URL: \(checkFileExistsURL.absoluteString)")
        print("   当前服务器配置: \(serverHost):\(serverPort)")
        
        var request = URLRequest(url: checkFileExistsURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 10  // 10秒超时
        
        // 构建请求体（包含 folder 参数）
        var requestBody: [String: String] = [
            "fileName": fileName,
            "fileType": fileType
        ]
        
        // 🔥 如果有自定义文件夹，添加到请求体
        if !folder.isEmpty {
            requestBody["folder"] = folder
        }
        
        request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)
        
        print("   发送检查请求...")
        
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
            print("   ✅ 收到响应")
        } catch {
            print("   ❌ 网络请求失败: \(error.localizedDescription)")
            if let urlError = error as? URLError {
                print("   错误代码: \(urlError.code.rawValue)")
                print("   错误详情: \(urlError)")
            }
            throw error
        }
        
        guard let httpResponse = response as? HTTPURLResponse else {
            print("   ❌ 响应类型无效")
            throw NSError(domain: "CheckError", code: -1, userInfo: [NSLocalizedDescriptionKey: "无效的响应"])
        }
        
        print("   响应状态码: \(httpResponse.statusCode)")
        
        guard httpResponse.statusCode == 200 else {
            let errorMsg = String(data: data, encoding: .utf8) ?? "未知错误"
            print("   ❌ 检查失败: \(errorMsg)")
            throw NSError(domain: "CheckError", code: httpResponse.statusCode, 
                        userInfo: [NSLocalizedDescriptionKey: "检查失败: \(errorMsg)"])
        }
        
        // 解析响应
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let exists = json["exists"] as? Bool {
            print("   ✅ 检查结果: 文件\(exists ? "已存在" : "不存在")")
            
            // 🔥 缓存结果，避免重复请求
            fileExistsCache[cacheKey] = exists
            
            return exists
        }
        
        throw NSError(domain: "CheckError", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法解析响应"])
    }
    
    // MARK: - 上传相关方法
    
    // 上传单个图片（返回结果，支持元数据）
    private func uploadSingleImage(data: Data, fileName: String = "image.jpg", asset: PHAsset? = nil) async throws {
        // 确保文件名不为空
        let actualFileName = fileName.isEmpty ? "image_\(UUID().uuidString.prefix(8)).jpg" : fileName
        
        print("📤 准备上传图片: \(actualFileName), 大小: \(data.count) 字节")
        print("   上传URL: \(serverURL.absoluteString)")
        print("   当前服务器配置: \(serverHost):\(serverPort)")
        
        // 🔍 检查并打印EXIF信息
        if EXIFHelper.hasEXIFData(in: data) {
            print("   ✅ 图片包含EXIF数据，将保留元数据上传")
            EXIFHelper.printEXIFInfo(from: data)
        } else {
            print("   ⚠️ 警告：图片不包含EXIF数据（可能已丢失拍摄时间等元数据）")
        }
        
        // 🔑 提取完整的图片元数据
        let completeMetadata = EXIFHelper.extractCompleteMetadata(from: data, asset: asset)
        
        // 序列化为JSON
        var metadataJSON: Data?
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            metadataJSON = try encoder.encode(completeMetadata)
            
            if let jsonString = String(data: metadataJSON!, encoding: .utf8) {
                print("📦 完整图片元数据JSON:")
                print(jsonString)
            }
        } catch {
            print("⚠️ 无法序列化元数据: \(error)")
        }
        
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
        
        let boundary = UUID().uuidString
        
        // 🔑 使用自定义输入流（支持元数据）
        let inputStream = ImageMultipartInputStream(
            imageData: data,
            boundary: boundary,
            filename: actualFileName,
            contentType: contentType,
            metadata: metadataJSON
        )
        
        var request = URLRequest(url: serverURL)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("\(inputStream.totalLength)", forHTTPHeaderField: "Content-Length")
        request.timeoutInterval = 60  // 60秒超时
        
        // 使用流式上传
        request.httpBodyStream = inputStream
        
        print("   请求体大小: \(inputStream.totalLength) 字节")
        print("   上传URL: \(serverURL)")
        print("   开始上传...")
        
        let (responseData, response): (Data, URLResponse)
        do {
            (responseData, response) = try await URLSession.shared.data(for: request)
            print("   ✅ 上传完成，收到响应")
        } catch {
            print("   ❌ 上传失败: \(error.localizedDescription)")
            if let urlError = error as? URLError {
                print("   错误代码: \(urlError.code.rawValue)")
                switch urlError.code {
                case .timedOut:
                    print("   原因: 请求超时")
                case .cannotConnectToHost:
                    print("   原因: 无法连接到服务器")
                case .networkConnectionLost:
                    print("   原因: 网络连接丢失")
                case .notConnectedToInternet:
                    print("   原因: 未连接到网络")
                default:
                    print("   错误详情: \(urlError)")
                }
            }
            throw error
        }
        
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
    
    // MARK: - 断点续传上传视频
    
    /// 使用断点续传方式上传视频
    /// - Parameters:
    ///   - url: 视频文件路径
    ///   - fileName: 文件名（可选）
    ///   - creationDate: 创建时间（可选）
    ///   - asset: PHAsset 引用（用于获取 localIdentifier）
    ///   - progressHandler: 进度回调
    private func uploadSingleVideoResumable(url: URL, fileName: String? = nil, creationDate: Date? = nil, asset: PHAsset? = nil, progressHandler: ((Double, String, String, String, String, String) -> Void)? = nil) async throws {
        // 检查文件是否存在
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw URLError(.fileDoesNotExist)
        }
        
        // 获取文件信息
        let actualFileName = fileName ?? url.lastPathComponent
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = (attrs[.size] as? Int64) ?? 0
        
        print("📤 [断点续传] 准备上传视频: \(actualFileName)")
        print("   文件大小: \(formatBytes(fileSize))")
        
        // 获取 assetId（用于断点续传识别）
        let assetId: String
        if let asset = asset {
            assetId = asset.localIdentifier
            print("   assetId: \(assetId)")
        } else {
            // 非 PHAsset 文件，使用文件名+大小+修改时间生成唯一ID
            let modDate = (attrs[.modificationDate] as? Date) ?? Date()
            assetId = "\(actualFileName)_\(fileSize)_\(Int(modDate.timeIntervalSince1970))"
            print("   生成 assetId: \(assetId)")
        }
        
        // 🔑 提取完整的视频元数据
        let completeMetadata = await VideoMetadataHelper.extractCompleteMetadata(from: url, asset: asset)
        var metadataJSON: String? = nil
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let jsonData = try encoder.encode(completeMetadata)
            metadataJSON = String(data: jsonData, encoding: .utf8)
        } catch {
            print("⚠️ 无法序列化元数据: \(error)")
        }
        
        // 确定 Content-Type
        let fileExtension = (actualFileName as NSString).pathExtension.lowercased()
        let contentType: String
        switch fileExtension {
        case "mov": contentType = "video/quicktime"
        case "mp4": contentType = "video/mp4"
        case "m4v": contentType = "video/x-m4v"
        default: contentType = "video/quicktime"
        }
        
        // 配置断点续传管理器
        guard !serverHost.isEmpty else {
            throw NSError(domain: "UploadError", code: -1, 
                         userInfo: [NSLocalizedDescriptionKey: "服务器未配置"])
        }
        
        let baseURL = URL(string: "http://\(serverHost):\(serverPort)")!
        ResumableUploadManager.shared.configure(baseURL: baseURL)
        
        // 开始上传
        let startTime = Date()
        var lastReportedProgress: Double = 0
        
        // 监听上传进度
        let uploadManager = ResumableUploadManager.shared
        
        // 使用 Combine 监听进度变化
        let progressTask = Task { @MainActor in
            var lastUpdateTime = Date()
            
            while !Task.isCancelled {
                let progress = uploadManager.uploadProgress
                let speed = uploadManager.uploadSpeed
                let uploaded = uploadManager.uploadedSize
                let total = uploadManager.totalSize
                let estimated = uploadManager.estimatedTime
                
                // 只在进度变化时回调
                if progress != lastReportedProgress {
                    lastReportedProgress = progress
                    let elapsed = formatTimeInterval(Date().timeIntervalSince(startTime))
                    progressHandler?(progress, speed, uploaded, total, estimated, elapsed)
                    lastUpdateTime = Date()
                }
                
                // 上传完成时退出
                if uploadManager.status == .completed || 
                   uploadManager.status == .failed || 
                   uploadManager.status == .cancelled {
                    break
                }
                
                try? await Task.sleep(nanoseconds: 100_000_000) // 100ms
            }
        }
        
        defer {
            progressTask.cancel()
        }
        
        // 执行断点续传上传
        let success = try await uploadManager.uploadVideoFile(
            fileURL: url,
            assetId: assetId,
            fileName: actualFileName,
            fileSize: fileSize,
            contentType: contentType,
            metadata: metadataJSON
        )
        
        if success {
            print("✅ [断点续传] 视频上传成功: \(actualFileName)")
        } else {
            throw NSError(domain: "UploadError", code: -1, 
                         userInfo: [NSLocalizedDescriptionKey: "断点续传上传失败"])
        }
    }
    
    // 上传单个视频（流式上传版本 - 避免内存溢出）【备用：非断点续传】
    private func uploadSingleVideo(url: URL, fileName: String? = nil, creationDate: Date? = nil, asset: PHAsset? = nil, progressHandler: ((Double, String, String, String, String, String) -> Void)? = nil) async throws {
        // 检查文件是否存在
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw URLError(.fileDoesNotExist)
        }
        
        // 🔍 检查并打印视频元数据
        print("📤 准备上传视频: \(url.lastPathComponent)")
        if await VideoMetadataHelper.hasMetadata(in: url) {
            print("   ✅ 视频包含元数据，将保留创建时间等信息")
            await VideoMetadataHelper.printMetadata(from: url)
        } else {
            print("   ⚠️ 警告：视频不包含元数据（可能已丢失创建时间等信息）")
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
        
        // 🔑 提取完整的视频元数据
        let completeMetadata = await VideoMetadataHelper.extractCompleteMetadata(from: url, asset: asset)
        
        // 序列化为JSON
        var metadataJSON: Data?
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            metadataJSON = try encoder.encode(completeMetadata)
            
            if let jsonString = String(data: metadataJSON!, encoding: .utf8) {
                print("📦 完整元数据JSON:")
                print(jsonString)
            }
        } catch {
            print("⚠️ 无法序列化元数据: \(error)")
        }
        
        // 创建流式输入流（只在需要时读取文件数据，不会一次性加载整个文件）
        let inputStream = MultipartFormInputStream(
            fileURL: url,
            boundary: boundary,
            filename: filename,
            contentType: contentType,
            metadata: metadataJSON  // 🔑 传递元数据JSON
        )
        
        var request = URLRequest(url: videoUploadURL)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        
        // 设置请求体长度
        request.setValue("\(inputStream.totalLength)", forHTTPHeaderField: "Content-Length")
        
        // 🔑 关键：传递原始创建时间（避免使用临时文件的创建时间）
        if let creationDate = creationDate {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let creationDateString = formatter.string(from: creationDate)
            request.setValue(creationDateString, forHTTPHeaderField: "X-Original-Creation-Date")
            print("   📅 原始创建时间: \(creationDateString)")
            print("   ⚠️ 注意：临时文件的创建时间可能不同，请使用此Header中的时间")
        } else {
            print("   ⚠️ 警告：没有原始创建时间信息")
        }
        
        // 使用流式上传
        request.httpBodyStream = inputStream
        
        // 创建 URLSession 配置
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 300  // 5分钟超时
        configuration.timeoutIntervalForResource = 3600  // 1小时资源超时
        
        // 如果提供了进度回调，使用自定义 session
        if let progressHandler = progressHandler {
            let delegate = UploadDelegate()
            let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
            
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
            
            // 使用流式请求上传
            let (responseData, response) = try await session.data(for: request)
            session.finishTasksAndInvalidate()
            
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                throw URLError(.badServerResponse)
            }
            
            print("✅ 上传视频成功（流式上传）: \(filename)")
        } else {
            let session = URLSession(configuration: configuration)
            let (responseData, response) = try await session.data(for: request)
            session.finishTasksAndInvalidate()
            
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                throw URLError(.badServerResponse)
            }
            
            print("✅ 上传视频成功（流式上传）: \(filename)")
        }
    }
    
    // 上传单个 Live Photo（图片 + 视频）- 流式上传版本
    private func uploadSingleLivePhoto(imageData: Data, videoURL: URL, fileName: String = "livephoto", imageAsset: PHAsset? = nil, videoAsset: PHAsset? = nil, progressHandler: ((Double, String, String, String, String, String) -> Void)? = nil) async throws {
        // 检查视频文件是否存在
        guard FileManager.default.fileExists(atPath: videoURL.path) else {
            throw URLError(.fileDoesNotExist)
        }
        
        // 获取视频文件大小（用于日志）
        let videoSize = (try? FileManager.default.attributesOfItem(atPath: videoURL.path)[.size] as? Int64) ?? 0
        print("📤 上传 Live Photo（流式+完整元数据）: 图片=\(imageData.count)字节, 视频=\(videoSize)字节, 文件名: \(fileName)")
        
        // 🔍 验证图片EXIF数据
        if EXIFHelper.hasEXIFData(in: imageData) {
            print("   ✅ Live Photo图片包含EXIF数据")
        } else {
            print("   ⚠️ Live Photo图片不包含EXIF数据")
        }
        
        // 🔍 验证视频元数据
        if await VideoMetadataHelper.hasMetadata(in: videoURL) {
            print("   ✅ Live Photo视频包含元数据")
        } else {
            print("   ⚠️ Live Photo视频不包含元数据")
        }
        
        // 📊 提取完整元数据
        let imageMetadata = EXIFHelper.extractCompleteMetadata(from: imageData, asset: imageAsset)
        let videoMetadata = await VideoMetadataHelper.extractCompleteMetadata(from: videoURL, asset: videoAsset)
        
        let livePhotoMetadata = LivePhotoCompleteMetadata(
            imageMetadata: imageMetadata,
            videoMetadata: videoMetadata
        )
        
        // 将元数据序列化为JSON
        var metadataData: Data?
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            metadataData = try encoder.encode(livePhotoMetadata)
            
            if let jsonString = String(data: metadataData!, encoding: .utf8) {
                print("   📊 Live Photo完整元数据（JSON预览）:")
                print(jsonString.prefix(500))
            }
        } catch {
            print("   ⚠️ 元数据序列化失败: \(error)")
        }
        
        // 生成图片和视频的文件名
        let baseFileName = (fileName as NSString).deletingPathExtension
        let imageFileName = "\(baseFileName).heic"
        let videoFileName = "\(baseFileName).mov"
        
        let boundary = UUID().uuidString
        
        // 创建流式输入流（图片用Data，视频用流式读取，元数据用JSON）
        let inputStream = LivePhotoMultipartInputStream(
            imageData: imageData,
            videoURL: videoURL,
            boundary: boundary,
            imageFileName: imageFileName,
            videoFileName: videoFileName,
            metadata: metadataData
        )
        
        var request = URLRequest(url: livePhotoUploadURL)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("\(inputStream.totalLength)", forHTTPHeaderField: "Content-Length")
        
        // 使用流式上传
        request.httpBodyStream = inputStream
        
        // 创建 URLSession 配置
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 300
        configuration.timeoutIntervalForResource = 3600
        
        // 如果提供了进度回调，使用自定义 session
        if let progressHandler = progressHandler {
            let delegate = UploadDelegate()
            let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
            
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
            
            let (responseData, response) = try await session.data(for: request)
            session.finishTasksAndInvalidate()
            
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                throw URLError(.badServerResponse)
            }
            
            print("✅ Live Photo 上传成功（流式）: \(fileName)")
        } else {
            let session = URLSession(configuration: configuration)
            let (responseData, response) = try await session.data(for: request)
            session.finishTasksAndInvalidate()
            
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                throw URLError(.badServerResponse)
            }
            
            print("✅ Live Photo 上传成功（流式）: \(fileName)")
        }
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
        
        // 检查文件是否存在
        guard FileManager.default.fileExists(atPath: videoURL.path) else {
            uploadStatus = "❌ 无法读取视频文件"
            return
        }
        
        // 获取视频文件大小
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: videoURL.path)[.size] as? Int64) ?? 0
        print("📤 准备上传视频（流式），大小: \(fileSize) 字节")
        
        do {
            // 使用流式上传（避免内存溢出）
            try await uploadSingleVideo(url: videoURL, fileName: "livephoto.mov")
            
            print("✅ 视频上传成功（流式上传）")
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
        
        // 检查视频文件是否存在
        guard FileManager.default.fileExists(atPath: videoURL.path) else {
            uploadStatus = "❌ 无法读取视频文件"
            return
        }
        
        // 获取视频文件大小
        let videoSize = (try? FileManager.default.attributesOfItem(atPath: videoURL.path)[.size] as? Int64) ?? 0
        
        print("📤 准备上传完整Live Photo（流式+完整元数据）")
        print("   图片大小: \(imageData.count) 字节")
        print("   视频大小: \(videoSize) 字节")
        
        // 重置进度
        uploadProgress = 0
        
        do {
            // 使用流式上传（避免内存溢出，传递完整元数据）
            // Live Photo 的图片和视频都来自同一个 PHAsset
            try await uploadSingleLivePhoto(imageData: imageData, videoURL: videoURL, fileName: "livephoto", imageAsset: selectedAsset, videoAsset: selectedAsset) { progress, speed, uploaded, total, estimatedTime, elapsed in
                Task { @MainActor in
                    self.uploadProgress = progress
                    
                    if !speed.isEmpty {
                        self.uploadStatus = "上传中: \(uploaded)/\(total) (\(Int(progress * 100))%) - \(speed)"
                    } else {
                        self.uploadStatus = "上传中: \(uploaded)/\(total) (\(Int(progress * 100))%)"
                    }
                }
            }
            
            // 上传完成
            print("✅ 完整Live Photo上传成功（流式上传）")
            uploadStatus = "✅ 完整Live Photo上传成功！"
            uploadProgress = 1.0
        } catch {
            print("❌ Live Photo上传失败: \(error.localizedDescription)")
            uploadStatus = "❌ Live Photo上传失败: \(error.localizedDescription)"
            uploadProgress = 0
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
        
        // 检查文件是否存在
        guard FileManager.default.fileExists(atPath: videoURL.path) else {
            uploadStatus = "❌ 无法读取视频文件"
            return
        }
        
        // 获取视频文件大小（用于日志显示）
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: videoURL.path)[.size] as? Int64) ?? 0
        
        print("📤 准备上传视频（流式上传）")
        print("   视频大小: \(fileSize) 字节 (\(formatBytes(fileSize)))")
        print("   视频时长: \(String(format: "%.1f", videoDuration))秒")
        
        // 获取视频文件扩展名
        let fileExtension = videoURL.pathExtension.lowercased()
        let filename: String
        
        switch fileExtension {
        case "mov":
            filename = "video.mov"
        case "mp4":
            filename = "video.mp4"
        case "m4v":
            filename = "video.m4v"
        default:
            filename = "video.\(fileExtension)"
        }
        
        // 重置进度状态
        uploadProgress = 0
        uploadSpeed = ""
        uploadedSize = ""
        totalSize = formatBytes(fileSize)
        estimatedTimeRemaining = ""
        elapsedTime = ""
        
        do {
            // 🔥 使用断点续传方式上传（支持网络中断后继续）
            try await uploadSingleVideoResumable(url: videoURL, fileName: filename, asset: selectedAsset) { progress, speed, uploaded, total, estimatedTime, elapsed in
                Task { @MainActor in
                    self.uploadProgress = progress
                    self.uploadSpeed = speed
                    self.uploadedSize = uploaded
                    self.totalSize = total
                    self.estimatedTimeRemaining = estimatedTime
                    self.elapsedTime = elapsed
                }
            }
            
            // 上传完成
            uploadProgress = 1.0
            print("✅ 视频上传成功（断点续传）")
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
    }
    
    // MARK: - 浏览Tab（新增功能）
    private var browserTab: some View {
        Group {
            if let server = selectedServer {
                ServerBrowserView(serverInfo: server)
            } else {
                noBrowserServerSelectedView
            }
        }
        .sheet(isPresented: $showBrowserServerSelection) {
            // 🆕 使用统一的 ServerSelectionView，设置 triggerUpload: false
            ServerSelectionView(
                serverDiscovery: serverDiscovery,
                selectedServer: $selectedServer,
                serverHost: $serverHost,
                serverPort: $serverPort,
                isPresented: $showBrowserServerSelection,
                shouldStartUpload: $shouldStartUpload,
                showToast: $showToast,
                toastMessage: $toastMessage,
                triggerUpload: false  // 🔑 关键：浏览模式不触发上传
            )
        }
    }
    
    private var noBrowserServerSelectedView: some View {
        VStack(spacing: 20) {
            Image(systemName: "server.rack")
                .font(.system(size: 60))
                .foregroundColor(.gray)

            Text("请先选择服务器")
                .font(.headline)
                .foregroundColor(.secondary)

            Text("选择服务器后即可浏览图片")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            Button {
                showBrowserServerSelection = true
            } label: {
                Label("选择服务器", systemImage: "server.rack")
                    .font(.body)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }
}

// MARK: - 服务器选择视图

// MARK: - ✅ 已提取：UI组件 → Views/Components/
// ServerSelectionView.swift (原第3316-3692行)
// LivePhotoView.swift (原第3702-3717行)
// VideoPlayerView.swift (原第3719-3746行)
// VideoTransferable.swift (原第3748-3766行)
// MediaItemRow.swift (原第3768-3952行)
// CustomMediaPicker.swift (原第3954-4388行)
// MediaGridCell.swift (原第4390-4465行)
// CircularProgressView.swift (原第4467-4505行)
// AirDropServerCard.swift (原第4507-4560行)
// SettingsView.swift (原第4562-4630行)


