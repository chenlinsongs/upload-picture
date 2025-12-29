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
    
    // UI 状态
    @Published var showSearch: Bool = false
    @Published var selectedFile: FileSystemItem?
    
    // MARK: - Private Properties
    
    private var navigationStack: [String] = ["/"]
    private let mediaService: ServerMediaService
    private let cacheManager: ServerMediaCache
    private var thumbnailTasks: [String: Task<Void, Never>] = [:]
    private var loadingTask: Task<Void, Never>? // 🆕 主加载任务
    private let semaphore = AsyncSemaphore(value: 3) // 最多3个并发
    
    // MARK: - Computed Properties
    
    /// 当前选中的根目录（别名，兼容旧代码）
    var currentRoot: MediaRoot? {
        selectedRoot
    }
    
    /// 获取服务器基础 URL
    var serverBaseURL: String {
        mediaService.baseURLString
    }
    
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
        } catch {
            errorMessage = "加载相册库失败: \(error.localizedDescription)"
        }
    }
    
    func refreshRoots() async {
        await loadRoots()
    }
    
    func selectRoot(_ root: MediaRoot) async {
        // 取消所有进行中的任务
        cancelAllTasks()
        
        selectedRoot = root
        navigationStack = ["/"]
        currentPath = "/"
        
        // 清空数据，显示加载状态
        folders = []
        files = []
        isLoading = true
        
        await loadCurrentDirectory()
    }
    
    func deselectRoot() {
        selectedRoot = nil
        navigationStack = ["/"]
        currentPath = "/"
        folders = []
        files = []
        cancelAllTasks()
    }
    
    // MARK: - 文件夹浏览
    
    func loadCurrentDirectory() async {
        guard let root = selectedRoot else { return }
        
        // 注意：isLoading 应该在调用前就已经设置为 true
        errorMessage = nil
        
        print("⏱️ 开始加载目录: \(currentPath)")
        let startTime = Date()
        
        do {
            let result = try await mediaService.browseFolder(
                rootId: root.id,
                path: currentPath
            )
            
            let networkTime = Date().timeIntervalSince(startTime)
            print("⏱️ 网络请求耗时: \(String(format: "%.2f", networkTime))秒, 文件数: \(result.items.count)")
            
            folders = result.items.filter { $0.isFolder }
            files = result.items.filter { $0.isMediaFile }
            
            let totalTime = Date().timeIntervalSince(startTime)
            print("⏱️ 总耗时: \(String(format: "%.2f", totalTime))秒, 文件夹: \(folders.count), 媒体: \(files.count)")
            
            // ✅ 立即显示界面
            isLoading = false
            
            // ⚠️ 不再自动加载所有缩略图，改为按需懒加载
            // 缩略图将在 MediaCard 的 .onAppear 中加载
            
        } catch {
            errorMessage = "加载失败: \(error.localizedDescription)"
            isLoading = false
            print("❌ 加载失败: \(error)")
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
        // 刷新时不清空数据，直接重新加载
        isLoading = true
        await loadCurrentDirectory()
    }
    
    // MARK: - 缩略图加载
    
    /// 🆕 懒加载单个文件的缩略图（按需加载）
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
        // 检查缓存
        let cacheKey = "\(rootId)_\(file.id)"
        if let cached = cacheManager.getThumbnail(for: cacheKey) {
            updateFileThumbnail(fileId: file.id, image: cached)
            return
        }
        
        // 并发控制
        await semaphore.wait()
        defer {
            // 使用Task异步调用signal，避免阻塞
            Task {
                await semaphore.signal()
            }
        }
        
        do {
            let data = try await mediaService.loadThumbnail(
                rootId: rootId,
                fileId: file.id
            )
            
            if let uiImage = UIImage(data: data) {
                let image = Image(uiImage: uiImage)
                cacheManager.cacheThumbnail(image, for: cacheKey)
                updateFileThumbnail(fileId: file.id, image: image)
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
    
    // MARK: - 缓存访问
    
    /// 获取缓存的全尺寸图片
    func getCachedFullImage(for cacheKey: String) -> Data? {
        return cacheManager.getFullImage(for: cacheKey)
    }
    
    /// 缓存全尺寸图片
    func cacheFullImage(_ data: Data, for cacheKey: String) {
        cacheManager.cacheFullImage(data, for: cacheKey)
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
                // Live Photo 暂时按图片处理
                try await PHPhotoLibrary.shared().performChanges {
                    let creationRequest = PHAssetCreationRequest.forAsset()
                    creationRequest.addResource(with: .photo, data: data, options: nil)
                }
                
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
}

