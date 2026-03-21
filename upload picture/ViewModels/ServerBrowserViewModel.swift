import Foundation
import SwiftUI
import Photos
import Combine

@MainActor
class ServerBrowserViewModel: ObservableObject {
    // MARK: - Published Properties
    
    // 根目录相关
    @Published var mediaRoots: [MediaRoot] = []
    @Published var selectedRoot: MediaRoot?
    @Published var isLoadingRoots: Bool = false
    
    // 浏览状态
    @Published var currentPath: String = "/"
    @Published var folders: [FileSystemItem] = []
    @Published var files: [FileSystemItem] = []
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?
    
    // 🆕 分页状态
    @Published var currentPage: Int = 0
    @Published var totalItems: Int = 0
    @Published var hasMore: Bool = false
    @Published var isLoadingMore: Bool = false
    private let pageSize: Int = 50  // 每页大小
    
    // UI 状态
    @Published var showSearch: Bool = false
    @Published var selectedFile: FileSystemItem?
    @Published var selectedFileIndex: Int = 0  // 🆕 选中文件的索引（用于滑动预览）
    
    // MARK: - Private Properties
    
    private var navigationStack: [String] = ["/"]
    let mediaService: ServerMediaService  // 🔥 改为 internal，供 ImageDetailView 访问
    let cacheManager: ServerMediaCache  // 🔥 改为 internal，供 ImageDetailView 访问
    private var thumbnailTasks: [String: Task<Void, Never>] = [:]
    private var loadingTask: Task<Void, Never>? // 🆕 主加载任务
    private let semaphore = AsyncSemaphore(value: 15) // 🔥 增加并发数到15，提升加载速度
    
    // MARK: - 🔥 公开属性（供断点续传使用）
    
    /// 当前选中的根目录（别名，兼容旧代码）
    var currentRoot: MediaRoot? {
        return selectedRoot
    }
    
    /// 服务器基础 URL（供 Live Photo 等功能使用）
    var serverBaseURL: String {
        return mediaService.baseURLString
    }
    
    // MARK: - Computed Properties
    
    var isAtRoot: Bool {
        currentPath == "/" || currentPath.isEmpty
    }
    
    var canGoBack: Bool {
        navigationStack.count > 1
    }
    
    var breadcrumbs: [Breadcrumb] {
        var crumbs: [Breadcrumb] = []
        
        if let root = selectedRoot {
            crumbs.append(Breadcrumb(
                name: root.name,
                path: "/",
                isRoot: true
            ))
        }
        
        if !isAtRoot {
            let segments = currentPath.split(separator: "/")
            var accumulatedPath = ""
            for segment in segments {
                accumulatedPath += "/\(segment)"
                crumbs.append(Breadcrumb(
                    name: String(segment),
                    path: accumulatedPath,
                    isRoot: false
                ))
            }
        }
        
        return crumbs
    }
    
    // MARK: - Initialization
    
    init(
        mediaService: ServerMediaService,
        cacheManager: ServerMediaCache
    ) {
        self.mediaService = mediaService
        self.cacheManager = cacheManager
    }
    
    // MARK: - 根目录管理
    
    func loadRoots() async {
        isLoadingRoots = true
        defer { isLoadingRoots = false }
        
        do {
            mediaRoots = try await mediaService.fetchMediaRoots()
            
            // 如果只有一个根目录，自动选择
            if mediaRoots.count == 1 {
                await selectRoot(mediaRoots[0])
            }
        } catch is CancellationError {
            print("⚠️ 加载根目录被取消")
        } catch let error as URLError where error.code == .cancelled {
            print("⚠️ 加载根目录被取消")
        } catch {
            errorMessage = "加载相册库失败: \(error.localizedDescription)"
        }
    }
    
    func refreshRoots() async {
        await loadRoots()
    }
    
    func selectRoot(_ root: MediaRoot) async {
        print("🔹 selectRoot 开始: \(root.name)")
        
        // 🔥 只取消主加载任务，不取消缩略图任务
        loadingTask?.cancel()
        loadingTask = nil
        
        selectedRoot = root
        navigationStack = ["/"]
        currentPath = "/"
        
        // 清空显示数据
        print("🔹 清空 folders 和 files（画布立即显示）")
        folders = []
        files = []
        
        // 🔥 不设置 isLoading = true，让画布立即显示
        // isLoading 将在 loadCurrentDirectory 内部管理
        
        // 🔥 异步加载（不阻塞）
        print("🔹 启动后台加载任务")
        loadingTask = Task {
            await loadCurrentDirectory()
        }
        
        print("🔹 selectRoot 立即返回（画布已显示，数据后台加载）")
    }
    
    func deselectRoot() {
        print("🔹 deselectRoot 开始")
        selectedRoot = nil
        navigationStack = ["/"]
        currentPath = "/"
        folders = []
        files = []
        
        // 🔥 取消所有任务，防止后台继续加载
        cancelAllTasks()
        print("🔹 deselectRoot 完成，已取消所有任务")
    }
    
    // MARK: - 文件夹浏览
    
    /// 加载当前目录（首次/刷新时调用，从第0页开始）
    func loadCurrentDirectory() async {
        guard let root = selectedRoot else { return }
        
        errorMessage = nil
        
        // 🔥 重置分页状态
        currentPage = 0
        hasMore = false
        
        // 🔥 标记加载中（但不阻塞 UI，因为 overlay 只在初始状态显示）
        isLoading = true
        
        print("⏱️ 开始加载目录: \(currentPath) (page: 0)")
        let startTime = Date()
        
        do {
            let result = try await mediaService.browseFolder(
                rootId: root.id,
                path: currentPath,
                page: 0,
                pageSize: pageSize
            )
            
            let networkTime = Date().timeIntervalSince(startTime)
            print("⏱️ 网络请求耗时: \(String(format: "%.2f", networkTime))秒, 文件数: \(result.items.count)")
            
            // 🔥 立即更新数据并关闭加载状态
            folders = result.items.filter { $0.isFolder }
            files = result.items.filter { $0.isMediaFile }
            
            // 🆕 更新分页信息
            totalItems = result.totalItems ?? result.items.count
            hasMore = result.hasMore ?? false
            currentPage = 0
            
            isLoading = false
            
            let totalTime = Date().timeIntervalSince(startTime)
            print("⏱️ 总耗时: \(String(format: "%.2f", totalTime))秒, 文件夹: \(folders.count), 媒体: \(files.count)")
            print("📄 分页信息: 总数=\(totalItems), 当前页=\(currentPage), 还有更多=\(hasMore)")
            print("✅ 画布已显示，缩略图将按需懒加载")
            
            // ✅ 缩略图将在 MediaCard 的 .onAppear 中按需加载
            
        } catch is CancellationError {
            isLoading = false
            print("⚠️ 加载被取消（CancellationError）")
        } catch let error as URLError where error.code == .cancelled {
            isLoading = false
            print("⚠️ 加载被取消（URLError.cancelled）")
        } catch {
            errorMessage = "加载失败: \(error.localizedDescription)"
            isLoading = false
            print("❌ 加载失败: \(error)")
        }
    }
    
    /// 🆕 加载更多文件（分页加载下一页）
    func loadMoreFiles() async {
        guard let root = selectedRoot else { return }
        guard hasMore && !isLoadingMore else { return }
        
        isLoadingMore = true
        let nextPage = currentPage + 1
        
        print("📄 加载更多: page=\(nextPage)")
        let startTime = Date()
        
        do {
            let result = try await mediaService.browseFolder(
                rootId: root.id,
                path: currentPath,
                page: nextPage,
                pageSize: pageSize
            )
            
            let networkTime = Date().timeIntervalSince(startTime)
            print("⏱️ 加载更多耗时: \(String(format: "%.2f", networkTime))秒, 新增: \(result.items.count)")
            
            // 🔥 追加新数据（文件夹应该都在第一页返回了，这里主要是媒体文件）
            let newFolders = result.items.filter { $0.isFolder }
            let newFiles = result.items.filter { $0.isMediaFile }
            
            folders.append(contentsOf: newFolders)
            files.append(contentsOf: newFiles)
            
            // 🆕 更新分页信息
            hasMore = result.hasMore ?? false
            currentPage = nextPage
            
            isLoadingMore = false
            
            print("📄 已加载: 文件夹=\(folders.count), 媒体=\(files.count), 总数=\(totalItems), 还有更多=\(hasMore)")
            
        } catch is CancellationError {
            isLoadingMore = false
            print("⚠️ 加载更多被取消")
        } catch let error as URLError where error.code == .cancelled {
            isLoadingMore = false
            print("⚠️ 加载更多被取消")
        } catch {
            print("❌ 加载更多失败: \(error)")
            isLoadingMore = false
        }
    }
    
    func enterFolder(_ folder: FileSystemItem) {
        // 取消旧任务
        loadingTask?.cancel()
        cancelAllThumbnailTasks()
        
        // ✅ 乐观导航：立即更新路径和清空数据（同步执行，立即返回）
        navigationStack.append(folder.path)
        currentPath = folder.path
        folders = []
        files = []
        isLoading = true
        
        // ✅ 异步加载新数据（不阻塞当前调用）
        Task {
            await loadCurrentDirectory()
        }
    }
    
    func goBack() {
        guard canGoBack else { return }
        
        // 取消旧任务
        loadingTask?.cancel()
        cancelAllThumbnailTasks()
        
        // ✅ 乐观导航：立即更新路径和清空数据（同步执行，立即返回）
        navigationStack.removeLast()
        currentPath = navigationStack.last ?? "/"
        folders = []
        files = []
        isLoading = true
        
        // ✅ 异步加载新数据
        Task {
            await loadCurrentDirectory()
        }
    }
    
    func navigateTo(path: String) {
        // 取消旧任务
        loadingTask?.cancel()
        cancelAllThumbnailTasks()
        
        // 清理导航栈到指定路径
        while let last = navigationStack.last, last != path, canGoBack {
            navigationStack.removeLast()
        }
        
        // 如果路径不在栈中，添加它
        if navigationStack.last != path {
            navigationStack.append(path)
        }
        currentPath = path
        
        // ✅ 立即清空旧数据，显示加载状态（同步执行，立即返回）
        folders = []
        files = []
        isLoading = true
        
        // ✅ 异步加载新数据
        Task {
            await loadCurrentDirectory()
        }
    }
    
    func refresh() async {
        // 使用非结构化 Task 防止 .refreshable 取消导致网络请求被中断
        let task = Task {
            await loadCurrentDirectory()
        }
        await task.value
    }
    
    // MARK: - 缩略图加载（新版：由 MediaCard 自己管理状态）
    
    /// 从缓存获取缩略图（同步，快速）
    func getThumbnailFromCache(for cacheKey: String) -> Image? {
        return cacheManager.getThumbnail(for: cacheKey)
    }
    
    /// 下载缩略图并缓存（异步）
    func downloadThumbnail(for file: FileSystemItem) async -> Image? {
        guard let root = selectedRoot else { return nil }
        
        // 并发控制
        await semaphore.wait()
        defer {
            Task {
                await semaphore.signal()
            }
        }
        
        let cacheKey = "\(root.id)_\(file.id)"
        
        // 再次检查缓存（可能在等待信号量期间已被其他任务加载）
        if let cached = cacheManager.getThumbnail(for: cacheKey) {
            return cached
        }
        
        // 从网络加载
        do {
            let data = try await mediaService.loadThumbnail(
                rootId: root.id,
                fileId: file.id
            )
            
            // 🔥 直接缓存原始 Data，避免 Image 转换导致尺寸变化
            cacheManager.cacheThumbnailData(data, for: cacheKey)
            
            if let uiImage = UIImage(data: data) {
                return Image(uiImage: uiImage)
            }
        } catch {
            print("加载缩略图失败 [\(file.name)]: \(error)")
        }
        
        return nil
    }
    
    // MARK: - 旧版缩略图加载方法（保留兼容）
    
    /// 懒加载单个文件的缩略图（按需加载）
    func loadThumbnailForFile(_ file: FileSystemItem) {
        guard let root = selectedRoot else { return }
        
        // 如果已经有任务在加载，不重复创建
        if thumbnailTasks[file.id] != nil {
            return
        }
        
        // 如果已经有缩略图，不需要加载
        if file.thumbnailImage != nil {
            return
        }
        
        // 创建加载任务
        let task = Task { [weak self] in
            guard let self = self else { return }
            await self.loadSingleThumbnail(file: file, rootId: root.id)
        }
        thumbnailTasks[file.id] = task
    }
    
    private func loadSingleThumbnail(
        file: FileSystemItem,
        rootId: String
    ) async {
        // 使用并发控制
        await semaphore.wait()
        defer {
            Task {
                await semaphore.signal()
            }
        }
        
        let cacheKey = "\(rootId)_\(file.id)"
        
        // 检查缓存
        if let cached = cacheManager.getThumbnail(for: cacheKey) {
            await MainActor.run {
                updateFileThumbnail(fileId: file.id, image: cached)
            }
            return
        }
        
        // 缓存未命中，从网络加载
        do {
            let data = try await mediaService.loadThumbnail(
                rootId: rootId,
                fileId: file.id
            )
            
            // 🔥 直接缓存原始 Data
            cacheManager.cacheThumbnailData(data, for: cacheKey)
            
            if let uiImage = UIImage(data: data) {
                let image = Image(uiImage: uiImage)
                await MainActor.run {
                    updateFileThumbnail(fileId: file.id, image: image)
                }
            }
        } catch {
            print("加载缩略图失败 [\(file.name)]: \(error)")
        }
    }
    
    private func updateFileThumbnail(fileId: String, image: Image) {
        if let index = files.firstIndex(where: { $0.id == fileId }) {
            files[index].thumbnailImage = image
        }
    }
    
    /// 释放不可见的缩略图内存
    func releaseThumbnailForFile(_ file: FileSystemItem) {
        if let task = thumbnailTasks[file.id] {
            task.cancel()
            thumbnailTasks.removeValue(forKey: file.id)
        }
    }
    
    private func cancelAllThumbnailTasks() {
        for (_, task) in thumbnailTasks {
            task.cancel()
        }
        thumbnailTasks.removeAll()
    }
    
    private func cancelAllTasks() {
        loadingTask?.cancel()
        loadingTask = nil
        cancelAllThumbnailTasks()
    }
    
    // MARK: - 文件操作
    
    func previewFile(_ file: FileSystemItem) {
        // 🆕 记录选中文件在 files 数组中的索引
        if let index = files.firstIndex(where: { $0.id == file.id }) {
            selectedFileIndex = index
        }
        selectedFile = file
    }
    
    func loadFullImage(
        file: FileSystemItem, 
        progressHandler: @escaping (Double) -> Void = { _ in },
        detailHandler: @escaping (Int64, Int64, Double) -> Void = { _, _, _ in }
    ) async throws -> Data {
        guard let root = selectedRoot else {
            throw ServiceError.serverError("未选择根目录")
        }
        
        // 🆕 先检查缓存
        let cacheKey = "\(root.id)_\(file.id)_full"
        if let cachedData = cacheManager.getFullImage(for: cacheKey) {
            print("从缓存加载原图: \(file.name)")
            // 从缓存加载，立即完成
            await MainActor.run {
                progressHandler(1.0)
            }
            return cachedData
        }
        
        // 🆕 缓存未命中，从服务器下载（带进度和详细信息）
        print("从服务器下载原图: \(file.name)")
        let data = try await mediaService.downloadFile(
            rootId: root.id,
            fileId: file.id,
            progressHandler: progressHandler,
            detailHandler: detailHandler
        )
        
        // 🆕 缓存原图数据
        cacheManager.cacheFullImage(data, for: cacheKey)
        
        return data
    }
    
    func downloadFile(
        _ file: FileSystemItem, 
        progressHandler: @escaping (Double) -> Void = { _ in },
        detailHandler: @escaping (Int64, Int64, Double) -> Void = { _, _, _ in }
    ) async {
        guard let root = selectedRoot else { return }
        
        // 🔥 Live Photo 需要使用专门的方法，不能在这里处理
        if file.type == .livePhoto {
            await MainActor.run {
                errorMessage = "Live Photo 请在详情预览页中保存"
            }
            return
        }
        
        do {
            let data = try await mediaService.downloadFile(
                rootId: root.id,
                fileId: file.id,
                progressHandler: progressHandler,
                detailHandler: detailHandler
            )
            
            // 保存到相册
            await saveToPhotoLibrary(data: data, fileName: file.name, fileType: file.type)
        } catch {
            errorMessage = "下载失败: \(error.localizedDescription)"
        }
    }
    
    /// 直接保存数据到相册（供外部调用）
    func saveToPhotoLibraryDirect(data: Data, fileName: String, fileType: FileSystemItemType) async {
        await saveToPhotoLibrary(data: data, fileName: fileName, fileType: fileType)
    }
    
    private func saveToPhotoLibrary(data: Data, fileName: String, fileType: FileSystemItemType) async {
        // 检查相册权限
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        
        guard status == .authorized || status == .limited else {
            await MainActor.run {
                errorMessage = "需要相册权限才能保存媒体文件"
            }
            return
        }
        
        do {
            switch fileType {
            case .image:
                // 保存图片 - 直接使用数据
                try await PHPhotoLibrary.shared().performChanges {
                    let creationRequest = PHAssetCreationRequest.forAsset()
                    creationRequest.addResource(with: .photo, data: data, options: nil)
                }
                
            case .video:
                // 保存视频 - 需要先写入临时文件
                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString)
                    .appendingPathExtension(fileName.components(separatedBy: ".").last ?? "mp4")
                
                try data.write(to: tempURL)
                
                try await PHPhotoLibrary.shared().performChanges {
                    let creationRequest = PHAssetCreationRequest.forAsset()
                    creationRequest.addResource(with: .video, fileURL: tempURL, options: nil)
                }
                
                // 清理临时文件
                try? FileManager.default.removeItem(at: tempURL)
                
            case .livePhoto:
                // Live Photo 需要使用专门的方法保存（需要图片和视频文件）
                throw ServiceError.serverError("请使用 saveLivePhotoToPhotoLibrary 方法保存 Live Photo")
                
            case .folder:
                // 文件夹不应该到这里
                throw ServiceError.serverError("无法保存文件夹")
            }
            
            await MainActor.run {
                print("✅ 已保存到相册: \(fileName)")
            }
        } catch {
            await MainActor.run {
                errorMessage = "保存失败: \(error.localizedDescription)"
                print("❌ 保存到相册失败: \(error)")
            }
        }
    }
    
    // 🔥 保存 Live Photo 到相册（需要图片和视频文件的 URL）
    func saveLivePhotoToPhotoLibrary(imageURL: URL, videoURL: URL) async {
        // 检查相册权限
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        
        guard status == .authorized || status == .limited else {
            await MainActor.run {
                errorMessage = "需要相册权限才能保存媒体文件"
            }
            return
        }
        
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let creationRequest = PHAssetCreationRequest.forAsset()
                
                // 添加图片资源
                let imageOptions = PHAssetResourceCreationOptions()
                imageOptions.shouldMoveFile = false  // 不移动文件，保留原始临时文件
                creationRequest.addResource(with: .photo, fileURL: imageURL, options: imageOptions)
                
                // 添加视频资源（Live Photo 的动态部分）
                let videoOptions = PHAssetResourceCreationOptions()
                videoOptions.shouldMoveFile = false
                creationRequest.addResource(with: .pairedVideo, fileURL: videoURL, options: videoOptions)
            }
            
            await MainActor.run {
                print("✅ Live Photo 已保存到相册")
            }
        } catch {
            await MainActor.run {
                errorMessage = "保存 Live Photo 失败: \(error.localizedDescription)"
                print("❌ 保存 Live Photo 失败: \(error)")
            }
        }
    }
}

