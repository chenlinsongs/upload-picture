import Foundation
import Combine

/// 下载任务元信息（用于持久化）
struct DownloadTaskInfo: Codable {
    let taskId: String
    let rootId: String
    let fileId: String
    let fileName: String
    let urlString: String
    let createdAt: Date
    let downloadedBytes: Int64
    let totalBytes: Int64
    let progress: Double
}

/// 可恢复下载任务
class ResumableDownloadTask: NSObject, ObservableObject {
    let id: String
    let rootId: String
    let fileId: String
    let fileName: String
    let url: URL
    
    @Published var progress: Double = 0.0
    @Published var downloadedBytes: Int64 = 0
    @Published var totalBytes: Int64 = 0
    @Published var speed: Double = 0.0
    @Published var state: DownloadState = .waiting
    
    var dataTask: URLSessionDataTask?  // 🔥 改用 DataTask
    var tempFileURL: URL?  // 🔥 临时文件路径
    var downloadedData: Data?  // 🔥 下载完成后的数据
    
    private var startTime: Date?
    private var lastUpdateTime: Date?
    private var lastBytesWritten: Int64 = 0  // 🔥 用于计算增量速度
    private(set) var createdAt: Date
    
    enum DownloadState: Equatable {
        case waiting
        case downloading
        case paused
        case completed
        case failed(Error)
        case cancelled
        
        // 🔥 手动实现 Equatable，因为 Error 不遵循 Equatable
        static func == (lhs: DownloadState, rhs: DownloadState) -> Bool {
            switch (lhs, rhs) {
            case (.waiting, .waiting),
                 (.downloading, .downloading),
                 (.paused, .paused),
                 (.completed, .completed),
                 (.cancelled, .cancelled):
                return true
            case (.failed, .failed):
                // 两个 failed 状态视为相等（不比较具体的 Error）
                return true
            default:
                return false
            }
        }
    }
    
    init(rootId: String, fileId: String, fileName: String, url: URL) {
        // 🔥 使用 rootId 和 fileId 生成确定性的 ID（同一个文件永远是同一个 ID）
        // 替换路径分隔符，避免文件系统错误
        let safeFileId = fileId.replacingOccurrences(of: "/", with: "_")
        self.id = "\(rootId)_\(safeFileId)"
        
        self.rootId = rootId
        self.fileId = fileId
        self.fileName = fileName
        self.url = url
        self.createdAt = Date()
        super.init()
    }
    
    /// 转换为可持久化的信息
    func toInfo() -> DownloadTaskInfo {
        return DownloadTaskInfo(
            taskId: id,
            rootId: rootId,
            fileId: fileId,
            fileName: fileName,
            urlString: url.absoluteString,
            createdAt: createdAt,
            downloadedBytes: downloadedBytes,
            totalBytes: totalBytes,
            progress: progress
        )
    }
    
    func updateProgress(bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpected: Int64) {
        DispatchQueue.main.async {
            self.downloadedBytes = totalBytesWritten
            self.totalBytes = totalBytesExpected
            
            if totalBytesExpected > 0 {
                self.progress = Double(totalBytesWritten) / Double(totalBytesExpected)
            }
            
            // 计算速率
            if self.startTime == nil {
                self.startTime = Date()
                self.lastBytesWritten = 0
            }
            
            let now = Date()
            if let lastUpdate = self.lastUpdateTime {
                let interval = now.timeIntervalSince(lastUpdate)
                if interval > 0.5 {  // 每0.5秒更新一次速度
                    let bytesInInterval = totalBytesWritten - self.lastBytesWritten
                    self.speed = Double(bytesInInterval) / interval
                    self.lastBytesWritten = totalBytesWritten
                }
            } else {
                self.lastBytesWritten = totalBytesWritten
            }
            
            self.lastUpdateTime = now
        }
    }
    
    func reset() {
        progress = 0.0
        downloadedBytes = 0
        totalBytes = 0
        speed = 0.0
        startTime = nil
        lastUpdateTime = nil
    }
}

/// 断点续传下载管理器
class ResumableDownloadManager: NSObject, ObservableObject {
    static let shared = ResumableDownloadManager()
    
    @Published var activeTasks: [String: ResumableDownloadTask] = [:]
    
    private var session: URLSession!
    private let tempFileDirectory: URL  // 🔥 临时文件目录
    private let taskInfoDirectory: URL // 🔥 保存任务元信息
    private var fileHandles: [String: FileHandle] = [:]  // 🔥 文件句柄缓存
    
    override init() {
        // 创建存储目录
        let cacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        tempFileDirectory = cacheDir.appendingPathComponent("DownloadTemp", isDirectory: true)
        taskInfoDirectory = cacheDir.appendingPathComponent("DownloadTaskInfo", isDirectory: true)
        
        super.init()
        
        // 创建目录
        try? FileManager.default.createDirectory(at: tempFileDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: taskInfoDirectory, withIntermediateDirectories: true)
        
        // 配置 URLSession
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 3600 // 1小时
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        
        // 🔥 清理过期的任务（24小时以上）
        cleanupExpiredTasks()
    }
    
    /// 获取任务的临时文件路径
    private func tempFileURL(for taskId: String) -> URL {
        return tempFileDirectory.appendingPathComponent("\(taskId).tmp")
    }
    
    /// 获取临时文件的当前大小
    private func tempFileSize(for taskId: String) -> Int64 {
        let fileURL = tempFileURL(for: taskId)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let size = attrs[.size] as? Int64 else {
            return 0
        }
        return size
    }
    
    /// 开始下载任务
    func startDownload(rootId: String, fileId: String, fileName: String, baseURL: String) -> ResumableDownloadTask {
        print("🚀 startDownload() 被调用")
        print("   rootId: \(rootId)")
        print("   fileId: \(fileId)")
        print("   fileName: \(fileName)")
        print("   当前 activeTasks 数量: \(activeTasks.count)")
        
        // 🔥 检查内存中是否已存在活跃任务
        if let existingTask = activeTasks.values.first(where: { $0.rootId == rootId && $0.fileId == fileId }) {
            print("📋 发现内存中已有任务: \(fileName), 状态: \(existingTask.state)")
            
            // 如果任务已完成或取消，清理并重新创建
            if case .completed = existingTask.state {
                activeTasks.removeValue(forKey: existingTask.id)
                print("🔄 任务已完成，重新创建")
            } else if case .cancelled = existingTask.state {
                activeTasks.removeValue(forKey: existingTask.id)
                print("🔄 任务已取消，重新创建")
            } else {
                // 任务正在进行或暂停，恢复或继续
                print("⚠️ 发现已存在的任务（未清理？），直接返回")
                if existingTask.state == .paused {
                    resumeDownload(task: existingTask)
                }
                return existingTask
            }
        } else {
            print("✅ activeTasks 中没有找到任务，准备创建新任务")
        }
        
        // 构建 URL
        guard var urlComponents = URLComponents(string: "\(baseURL)/image/download") else {
            fatalError("Invalid URL")
        }
        urlComponents.queryItems = [
            URLQueryItem(name: "rootId", value: rootId),
            URLQueryItem(name: "fileId", value: fileId)
        ]
        
        guard let url = urlComponents.url else {
            fatalError("Failed to build URL")
        }
        
        // 创建任务
        let task = ResumableDownloadTask(rootId: rootId, fileId: fileId, fileName: fileName, url: url)
        task.tempFileURL = tempFileURL(for: task.id)
        activeTasks[task.id] = task
        
        print("🔍 检查临时文件，taskId: \(task.id)")
        
        // 🔥 检查临时文件,获取已下载字节数
        let alreadyDownloaded = tempFileSize(for: task.id)
        
        // 🔥 尝试恢复任务信息（总大小等）
        if let savedInfo = loadTaskInfo(taskId: task.id) {
            task.totalBytes = savedInfo.totalBytes
            // 🔥 以实际文件大小为准
            task.downloadedBytes = alreadyDownloaded
            if savedInfo.totalBytes > 0 {
                task.progress = Double(alreadyDownloaded) / Double(savedInfo.totalBytes)
            }
            print("📋 恢复任务信息: 总大小 \(savedInfo.totalBytes) bytes")
            print("📋 临时文件大小: \(alreadyDownloaded) bytes (\(Int(task.progress * 100))%)")
        } else {
            task.downloadedBytes = alreadyDownloaded
            print("⚠️ 未找到保存的任务信息，taskId: \(task.id)")
        }
        
        // 🔥 创建 HTTP Range 请求
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        
        if alreadyDownloaded > 0 {
            // 断点续传: 从已下载的位置继续
            request.setValue("bytes=\(alreadyDownloaded)-", forHTTPHeaderField: "Range")
            print("📥 断点续传: 从 \(alreadyDownloaded) bytes 继续下载")
        } else {
            print("📥 开始新下载: \(fileName)")
        }
        
        // 🔥 使用 DataTask (不是 DownloadTask!)
        let dataTask = session.dataTask(with: request)
        task.dataTask = dataTask
        dataTask.taskDescription = task.id
        dataTask.resume()
        
        DispatchQueue.main.async {
            task.state = .downloading
        }
        
        return task
    }
    
    /// 暂停下载
    func pauseDownload(task: ResumableDownloadTask) {
        guard let dataTask = task.dataTask else { return }
        
        // 🔥 直接取消,不需要 resumeData
        dataTask.cancel()
        
        // 关闭文件句柄
        closeFileHandle(for: task.id)
        
        DispatchQueue.main.async {
            // 获取实际已下载的字节数（从临时文件）
            let downloadedBytes = self.tempFileSize(for: task.id)
            task.downloadedBytes = downloadedBytes
            task.state = .paused
            
            // 保存任务信息
            self.saveTaskInfo(task)
            
            print("⏸ 暂停下载: \(task.fileName) (已下载: \(downloadedBytes) bytes)")
        }
    }
    
    /// 关闭文件句柄
    private func closeFileHandle(for taskId: String) {
        if let handle = fileHandles[taskId] {
            try? handle.close()
            fileHandles.removeValue(forKey: taskId)
        }
    }
    
    /// 恢复下载
    func resumeDownload(task: ResumableDownloadTask) {
        // 🔥 检查临时文件大小
        let alreadyDownloaded = tempFileSize(for: task.id)
        task.downloadedBytes = alreadyDownloaded
        
        // 🔥 创建 Range 请求
        var request = URLRequest(url: task.url)
        request.timeoutInterval = 60
        
        if alreadyDownloaded > 0 {
            request.setValue("bytes=\(alreadyDownloaded)-", forHTTPHeaderField: "Range")
            print("▶️ 恢复下载: \(task.fileName) 从 \(alreadyDownloaded) bytes")
        } else {
            print("📥 重新开始下载: \(task.fileName)")
        }
        
        let dataTask = session.dataTask(with: request)
        task.dataTask = dataTask
        dataTask.taskDescription = task.id
        dataTask.resume()
        
        DispatchQueue.main.async {
            task.state = .downloading
        }
    }
    
    /// 取消下载
    func cancelDownload(task: ResumableDownloadTask) {
        task.dataTask?.cancel()
        closeFileHandle(for: task.id)
        
        DispatchQueue.main.async {
            task.state = .cancelled
        }
        
        activeTasks.removeValue(forKey: task.id)
        
        // 🔥 清理临时文件和任务信息
        let tempFile = tempFileURL(for: task.id)
        try? FileManager.default.removeItem(at: tempFile)
        deleteTaskInfo(taskId: task.id)
        
        print("🚫 取消下载: \(task.fileName)")
    }
    
    /// 从内存中清理任务（但保留临时文件和 taskInfo）
    func cleanupTaskFromMemory(task: ResumableDownloadTask) {
        print("🧹 cleanupTaskFromMemory() 被调用")
        print("   taskId: \(task.id)")
        print("   清理前 activeTasks 数量: \(activeTasks.count)")
        
        activeTasks.removeValue(forKey: task.id)
        
        print("   清理后 activeTasks 数量: \(activeTasks.count)")
        print("   已从内存移除任务: \(task.fileName)")
    }
    
    /// 🔥 彻底清理特定文件的下载任务（包括磁盘上的临时文件和任务信息）
    func cleanupTaskCompletely(rootId: String, fileId: String) {
        // 生成 taskId
        let safeFileId = fileId.replacingOccurrences(of: "/", with: "_")
        let taskId = "\(rootId)_\(safeFileId)"
        
        print("🧹 彻底清理下载任务: \(taskId)")
        
        // 从内存移除
        activeTasks.removeValue(forKey: taskId)
        closeFileHandle(for: taskId)
        
        // 删除临时文件
        let tempFile = tempFileURL(for: taskId)
        if FileManager.default.fileExists(atPath: tempFile.path) {
            try? FileManager.default.removeItem(at: tempFile)
            print("   已删除临时文件")
        }
        
        // 删除任务信息
        deleteTaskInfo(taskId: taskId)
        print("   已删除任务信息")
    }
    
    
    // MARK: - 🔥 任务信息持久化
    
    /// 保存任务信息到磁盘
    private func saveTaskInfo(_ task: ResumableDownloadTask) {
        let info = task.toInfo()
        let fileURL = taskInfoDirectory.appendingPathComponent("\(task.id).json")
        
        do {
            let data = try JSONEncoder().encode(info)
            try data.write(to: fileURL)
            print("💾 保存任务信息: \(task.fileName)")
            print("   路径: \(fileURL.path)")
            print("   taskId: \(task.id)")
            print("   rootId: \(info.rootId)")
            print("   fileId: \(info.fileId)")
            print("   进度: \(Int(task.progress * 100))%, 已下载: \(task.downloadedBytes) bytes")
        } catch {
            print("❌ 保存任务信息失败: \(error)")
        }
    }
    
    /// 加载任务信息
    private func loadTaskInfo(taskId: String) -> DownloadTaskInfo? {
        let fileURL = taskInfoDirectory.appendingPathComponent("\(taskId).json")
        print("🔍 尝试加载任务信息，路径: \(fileURL.path)")
        
        guard let data = try? Data(contentsOf: fileURL) else {
            print("⚠️ 任务信息文件不存在或无法读取")
            return nil
        }
        
        guard let info = try? JSONDecoder().decode(DownloadTaskInfo.self, from: data) else {
            print("⚠️ 任务信息解码失败")
            return nil
        }
        
        print("✅ 成功加载任务信息")
        return info
    }
    
    /// 删除任务信息
    private func deleteTaskInfo(taskId: String) {
        let fileURL = taskInfoDirectory.appendingPathComponent("\(taskId).json")
        try? FileManager.default.removeItem(at: fileURL)
    }
    
    /// 🔥 检查文件是否有未完成的下载（用于UI检测）
    func hasUnfinishedDownload(rootId: String, fileId: String) -> DownloadTaskInfo? {
        print("🔍 hasUnfinishedDownload() 被调用")
        print("   查找 rootId: \(rootId)")
        print("   查找 fileId: \(fileId)")
        
        // 先检查活动任务
        print("   检查 activeTasks（数量: \(activeTasks.count)）")
        if let activeTask = activeTasks.values.first(where: { 
            $0.rootId == rootId && $0.fileId == fileId 
        }) {
            print("   ✅ 在 activeTasks 中找到")
            return activeTask.toInfo()
        }
        print("   activeTasks 中未找到")
        
        // 检查磁盘上的任务信息
        print("   检查磁盘: \(taskInfoDirectory.path)")
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: taskInfoDirectory, 
            includingPropertiesForKeys: [.creationDateKey]
        ) else {
            print("   ❌ 无法读取目录")
            return nil
        }
        
        print("   找到 \(files.count) 个文件")
        for fileURL in files where fileURL.pathExtension == "json" {
            let taskId = fileURL.deletingPathExtension().lastPathComponent
            print("   检查文件: \(taskId).json")
            
            if let info = loadTaskInfo(taskId: taskId) {
                print("      info.rootId: \(info.rootId)")
                print("      info.fileId: \(info.fileId)")
                
                if info.rootId == rootId && info.fileId == fileId {
                    print("   ✅ 在磁盘中找到匹配的任务")
                    return info
                }
            }
        }
        
        print("   ❌ 磁盘中也未找到")
        return nil
    }
    
    /// 🔥 恢复特定文件的下载
    func restoreDownload(rootId: String, fileId: String, baseURL: String) -> ResumableDownloadTask? {
        guard let info = hasUnfinishedDownload(rootId: rootId, fileId: fileId) else {
            return nil
        }
        
        // 检查是否已经在活动任务中
        if let existingTask = activeTasks[info.taskId] {
            return existingTask
        }
        
        guard let url = URL(string: info.urlString) else {
            print("⚠️ URL 无效")
            return nil
        }
        
        // 创建任务
        let task = ResumableDownloadTask(
            rootId: info.rootId, 
            fileId: info.fileId, 
            fileName: info.fileName, 
            url: url
        )
        task.tempFileURL = tempFileURL(for: task.id)
        
        // 🔥 从临时文件获取实际已下载的字节数
        let alreadyDownloaded = tempFileSize(for: task.id)
        task.downloadedBytes = alreadyDownloaded
        task.totalBytes = info.totalBytes
        
        if info.totalBytes > 0 {
            task.progress = Double(alreadyDownloaded) / Double(info.totalBytes)
        }
        
        DispatchQueue.main.async {
            task.state = .paused
        }
        
        activeTasks[task.id] = task
        
        print("🔄 恢复未完成的下载: \(task.fileName)")
        print("   临时文件: \(alreadyDownloaded) bytes")
        print("   总大小: \(info.totalBytes) bytes")
        print("   进度: \(Int(task.progress * 100))%")
        
        return task
    }
    
    /// 🔥 清理过期的任务（24小时以上）
    private func cleanupExpiredTasks() {
        guard let taskFiles = try? FileManager.default.contentsOfDirectory(
            at: taskInfoDirectory,
            includingPropertiesForKeys: [.creationDateKey]
        ) else {
            return
        }
        
        let now = Date()
        let expirationInterval: TimeInterval = 24 * 3600 // 24小时
        
        for fileURL in taskFiles where fileURL.pathExtension == "json" {
            let taskId = fileURL.deletingPathExtension().lastPathComponent
            
            if let info = loadTaskInfo(taskId: taskId) {
                let age = now.timeIntervalSince(info.createdAt)
                
                if age > expirationInterval {
                    // 超过24小时，清理
                    print("🧹 清理过期任务: \(info.fileName) (创建于 \(age/3600) 小时前)")
                    deleteTaskInfo(taskId: taskId)
                    // 清理临时文件
                    let tempFile = tempFileURL(for: taskId)
                    try? FileManager.default.removeItem(at: tempFile)
                } else {
                    let downloadedBytes = tempFileSize(for: taskId)
                    let progress = info.totalBytes > 0 ? Int(Double(downloadedBytes) / Double(info.totalBytes) * 100) : 0
                    print("📋 发现未完成的任务: \(info.fileName) (进度: \(progress)%)")
                }
            }
        }
    }
    
    /// 清理所有临时文件
    func clearAllTempFiles() {
        try? FileManager.default.removeItem(at: tempFileDirectory)
        try? FileManager.default.createDirectory(at: tempFileDirectory, withIntermediateDirectories: true)
    }
}

// MARK: - URLSessionDataDelegate

extension ResumableDownloadManager: URLSessionDataDelegate {
    
    /// 接收响应头，获取文件总大小
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, 
                    didReceive response: URLResponse, 
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        
        guard let taskId = dataTask.taskDescription,
              let task = activeTasks[taskId],
              let httpResponse = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            return
        }
        
        print("📡 收到响应: \(httpResponse.statusCode)")
        
        // 获取已下载的字节数
        let alreadyDownloaded = tempFileSize(for: taskId)
        
        // 🔥 解析文件总大小
        if httpResponse.statusCode == 206 {
            // 部分内容响应 (Range 请求成功)
            // Content-Range: bytes 8115276-22658737/22658738
            if let contentRange = httpResponse.value(forHTTPHeaderField: "Content-Range"),
               let totalBytesString = contentRange.components(separatedBy: "/").last,
               let totalBytes = Int64(totalBytesString) {
                task.totalBytes = totalBytes
                print("📊 总大小: \(totalBytes) bytes (Range 响应)")
            }
        } else if httpResponse.statusCode == 200 {
            // 完整内容响应
            let contentLength = httpResponse.expectedContentLength
            if alreadyDownloaded > 0 {
                // 服务器不支持 Range，但我们之前有下载过
                print("⚠️ 服务器不支持 Range 请求，需要重新下载")
                // 删除旧的临时文件
                let tempFile = tempFileURL(for: taskId)
                try? FileManager.default.removeItem(at: tempFile)
            }
            task.totalBytes = contentLength
            print("📊 总大小: \(contentLength) bytes")
        } else {
            print("❌ 意外的响应状态码: \(httpResponse.statusCode)")
            completionHandler(.cancel)
            return
        }
        
        completionHandler(.allow)
    }
    
    /// 接收数据并写入临时文件
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let taskId = dataTask.taskDescription,
              let task = activeTasks[taskId] else {
            return
        }
        
        let fileURL = tempFileURL(for: taskId)
        
        // 🔥 追加写入文件
        do {
            if let fileHandle = fileHandles[taskId] {
                // 使用缓存的文件句柄
                try fileHandle.seekToEnd()
                try fileHandle.write(contentsOf: data)
            } else {
                // 第一次写入，创建文件句柄
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    // 文件已存在（断点续传），打开并追加
                    let fileHandle = try FileHandle(forWritingTo: fileURL)
                    try fileHandle.seekToEnd()
                    try fileHandle.write(contentsOf: data)
                    fileHandles[taskId] = fileHandle
                } else {
                    // 新文件，创建它
                    try data.write(to: fileURL)
                    let fileHandle = try FileHandle(forWritingTo: fileURL)
                    fileHandles[taskId] = fileHandle
                }
            }
            
            // 🔥 更新进度
            let totalDownloaded = tempFileSize(for: taskId)
            task.updateProgress(bytesWritten: Int64(data.count), 
                              totalBytesWritten: totalDownloaded, 
                              totalBytesExpected: task.totalBytes)
            
        } catch {
            print("❌ 写入文件失败: \(error)")
            DispatchQueue.main.async {
                task.state = .failed(error)
            }
        }
    }
    
    /// 任务完成或出错
    func urlSession(_ session: URLSession, task: URLSessionTask, 
                   didCompleteWithError error: Error?) {
        
        guard let taskId = task.taskDescription,
              let downloadTask = activeTasks[taskId] else {
            return
        }
        
        // 关闭文件句柄
        closeFileHandle(for: taskId)
        
        if let error = error {
            let nsError = error as NSError
            
            // 检查是否是用户取消
            if nsError.code == NSURLErrorCancelled {
                // 用户暂停，保存任务信息
                saveTaskInfo(downloadTask)
                print("⏸ 下载已暂停: \(downloadTask.fileName)")
            } else {
                DispatchQueue.main.async {
                    downloadTask.state = .failed(error)
                }
                print("❌ 下载失败: \(downloadTask.fileName) - \(error.localizedDescription)")
            }
        } else {
            // 下载成功完成
            do {
                let fileURL = tempFileURL(for: taskId)
                let data = try Data(contentsOf: fileURL)
                
                downloadTask.downloadedData = data
                
                DispatchQueue.main.async {
                    downloadTask.state = .completed
                    print("✅ 下载完成: \(downloadTask.fileName), 大小: \(data.count) bytes")
                }
                
                // 清理临时文件和任务信息
                try? FileManager.default.removeItem(at: fileURL)
                deleteTaskInfo(taskId: taskId)
                
            } catch {
                DispatchQueue.main.async {
                    downloadTask.state = .failed(error)
                }
                print("❌ 读取下载文件失败: \(error)")
            }
        }
    }
}

