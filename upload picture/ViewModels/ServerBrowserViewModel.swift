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
        
        // 取消旧的加载任务
        loadingTask?.cancel()
        cancelAllThumbnailTasks()
        
        isLoading = true
        errorMessage = nil
        
        // 创建新的加载任务
        loadingTask = Task {
            do {
                let result = try await mediaService.browseFolder(
                    rootId: root.id,
                    path: currentPath
                )
                
                // 检查任务是否被取消
                guard !Task.isCancelled else {
                    return
                }
                
                folders = result.items.filter { $0.isFolder }
                files = result.items.filter { $0.isMediaFile }
                
                // 预加载缩略图
                await loadThumbnails(for: files, rootId: root.id)
                
            } catch {
                // 忽略取消错误
                if !Task.isCancelled {
                    errorMessage = "加载失败: \(error.localizedDescription)"
                }
            }
            
            isLoading = false
            loadingTask = nil
        }
        
        await loadingTask?.value
    }
    
    func enterFolder(_ folder: FileSystemItem) async {
        // 取消旧任务
        loadingTask?.cancel()
        
        navigationStack.append(folder.path)
        currentPath = folder.path
        await loadCurrentDirectory()
    }
    
    func goBack() async {
        guard canGoBack else { return }
        
        // 取消旧任务
        loadingTask?.cancel()
        
        navigationStack.removeLast()
        currentPath = navigationStack.last ?? "/"
        await loadCurrentDirectory()
    }
    
    func navigateTo(path: String) async {
        // 取消旧任务
        loadingTask?.cancel()
        
        // 清理导航栈到指定路径
        while let last = navigationStack.last, last != path, canGoBack {
            navigationStack.removeLast()
        }
        
        // 如果路径不在栈中，添加它
        if navigationStack.last != path {
            navigationStack.append(path)
        }
        currentPath = path
        await loadCurrentDirectory()
    }
    
    func refresh() async {
        await loadCurrentDirectory()
    }
    
    // MARK: - 缩略图加载
    
    private func loadThumbnails(
        for files: [FileSystemItem],
        rootId: String
    ) async {
        // 优先加载前20个
        let priorityFiles = Array(files.prefix(20))
        
        for file in priorityFiles {
            let task = Task {
                await loadSingleThumbnail(file: file, rootId: rootId)
            }
            thumbnailTasks[file.id] = task
        }
        
        // 等待优先级文件加载完成
        await withTaskGroup(of: Void.self) { group in
            for file in priorityFiles {
                group.addTask {
                    await self.loadSingleThumbnail(file: file, rootId: rootId)
                }
            }
        }
        
        // 后续文件延迟加载
        if files.count > 20 {
            let remainingFiles = Array(files.dropFirst(20))
            for file in remainingFiles {
                let task = Task {
                    await loadSingleThumbnail(file: file, rootId: rootId)
                }
                thumbnailTasks[file.id] = task
            }
        }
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
    
    func loadFullImage(file: FileSystemItem) async throws -> Data {
        guard let root = selectedRoot else {
            throw ServiceError.serverError("未选择根目录")
        }
        
        // 🆕 先检查缓存
        let cacheKey = "\(root.id)_\(file.id)_full"
        if let cachedData = cacheManager.getFullImage(for: cacheKey) {
            print("从缓存加载原图: \(file.name)")
            return cachedData
        }
        
        // 🆕 缓存未命中，从服务器下载
        print("从服务器下载原图: \(file.name)")
        let data = try await mediaService.downloadFile(
            rootId: root.id,
            fileId: file.id
        )
        
        // 🆕 缓存原图数据
        cacheManager.cacheFullImage(data, for: cacheKey)
        
        return data
    }
    
    func downloadFile(_ file: FileSystemItem) async {
        guard let root = selectedRoot else { return }
        
        do {
            let data = try await mediaService.downloadFile(
                rootId: root.id,
                fileId: file.id
            )
            
            // 保存到相册
            await saveToPhotoLibrary(data: data, fileName: file.name)
        } catch {
            errorMessage = "下载失败: \(error.localizedDescription)"
        }
    }
    
    private func saveToPhotoLibrary(data: Data, fileName: String) async {
        // 检查相册权限
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        
        guard status == .authorized || status == .limited else {
            await MainActor.run {
                errorMessage = "需要相册权限才能保存图片"
            }
            return
        }
        
        // 保存图片
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let creationRequest = PHAssetCreationRequest.forAsset()
                creationRequest.addResource(with: .photo, data: data, options: nil)
            }
            
            await MainActor.run {
                // 显示成功提示
                print("✅ 已保存到相册: \(fileName)")
                // 可以通过 errorMessage 或添加新的 successMessage 显示
            }
        } catch {
            await MainActor.run {
                errorMessage = "保存失败: \(error.localizedDescription)"
                print("❌ 保存到相册失败: \(error)")
            }
        }
    }
}

