import Foundation
import Photos
import Combine
import AVFoundation

/// 断点续传上传管理器
/// 负责分片上传视频文件，支持断点续传
class ResumableUploadManager: ObservableObject {
    
    // MARK: - 单例
    static let shared = ResumableUploadManager()
    
    // MARK: - 常量
    
    /// 默认分片大小：5MB（与服务端保持一致）
    static let defaultChunkSize: Int64 = 5 * 1024 * 1024
    
    /// 单个分片最大重试次数
    static let maxRetryCount = 3
    
    /// 重试间隔（秒）
    static let retryInterval: TimeInterval = 2.0
    
    // MARK: - 发布属性
    
    /// 当前上传进度（0.0 - 1.0）
    @Published var uploadProgress: Double = 0
    
    /// 上传速度（如 "5.2 MB/s"）
    @Published var uploadSpeed: String = ""
    
    /// 已上传大小（如 "25.5 MB"）
    @Published var uploadedSize: String = ""
    
    /// 总大小（如 "100 MB"）
    @Published var totalSize: String = ""
    
    /// 预计剩余时间（如 "2分30秒"）
    @Published var estimatedTime: String = ""
    
    /// 当前状态
    @Published var status: UploadStatus = .idle
    
    /// 当前正在上传的任务
    @Published var currentTask: UploadTaskInfo?
    
    // MARK: - 类型定义
    
    enum UploadStatus: String {
        case idle = "空闲"
        case preparing = "准备中"
        case uploading = "上传中"
        case paused = "已暂停"
        case completing = "合并中"
        case completed = "已完成"
        case failed = "失败"
        case cancelled = "已取消"
    }
    
    struct UploadTaskInfo {
        let uploadId: String
        let assetId: String
        let fileName: String
        let fileSize: Int64
        let chunkSize: Int64
        let totalChunks: Int
        var uploadedChunks: Set<Int>
        var isResumed: Bool
    }
    
    struct CheckResult {
        let exists: Bool
        let uploadId: String?
        let uploadedChunks: Set<Int>
        let progress: Double
        let totalChunks: Int
    }
    
    struct InitResult {
        let success: Bool
        let uploadId: String
        let chunkSize: Int64
        let totalChunks: Int
        let uploadedChunks: Set<Int>
        let resumed: Bool
        let error: String?
        let fileExists: Bool  // 🔥 新增：文件是否已存在
    }
    
    // MARK: - 私有属性
    
    private var baseURL: URL?
    private var isCancelled = false
    private var uploadStartTime: Date?
    private var bytesUploadedSinceStart: Int64 = 0
    
    // MARK: - 初始化
    
    private init() {}
    
    /// 配置服务器地址
    func configure(baseURL: URL) {
        self.baseURL = baseURL
    }
    
    // MARK: - 公开方法
    
    /// 上传视频（从 PHAsset）
    /// - Parameters:
    ///   - asset: 视频资源
    ///   - fileName: 文件名（可选，默认使用资源原始文件名）
    ///   - metadata: 视频元数据JSON（可选）
    /// - Returns: 是否成功
    func uploadVideo(asset: PHAsset, fileName: String? = nil, metadata: String? = nil) async throws -> Bool {
        guard let baseURL = self.baseURL else {
            throw UploadError.notConfigured
        }
        
        // 获取资源唯一标识
        let assetId = asset.localIdentifier
        
        // 导出视频到临时文件
        let (fileURL, actualFileName, fileSize) = try await exportVideo(asset: asset, preferredFileName: fileName)
        
        defer {
            // 清理临时文件
            try? FileManager.default.removeItem(at: fileURL)
        }
        
        return try await uploadVideoFile(
            fileURL: fileURL,
            assetId: assetId,
            fileName: actualFileName,
            fileSize: fileSize,
            contentType: getContentType(for: actualFileName),
            metadata: metadata
        )
    }
    
    /// 上传视频文件（从文件URL）
    /// - Parameters:
    ///   - fileURL: 文件路径
    ///   - assetId: 资源唯一标识（可选，如果没有PHAsset则自动生成）
    ///   - metadata: 视频元数据JSON（可选）
    /// - Returns: 是否成功
    func uploadVideoFile(
        fileURL: URL,
        assetId: String? = nil,
        fileName: String? = nil,
        fileSize: Int64? = nil,
        contentType: String? = nil,
        metadata: String? = nil
    ) async throws -> Bool {
        
        guard let baseURL = self.baseURL else {
            throw UploadError.notConfigured
        }
        
        // 重置状态
        await resetState()
        isCancelled = false
        
        // 获取文件信息
        let actualFileName = fileName ?? fileURL.lastPathComponent
        let actualFileSize: Int64
        if let size = fileSize {
            actualFileSize = size
        } else {
            let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
            actualFileSize = (attrs[.size] as? Int64) ?? 0
        }
        
        // 生成 assetId（如果没有提供）
        let actualAssetId = assetId ?? generateAssetId(from: fileURL)
        let actualContentType = contentType ?? getContentType(for: actualFileName)
        
        await updateStatus(.preparing)
        await updateTotalSize(actualFileSize)
        
        print("📤 开始断点续传上传: \(actualFileName)")
        print("   文件大小: \(formatBytes(actualFileSize))")
        print("   assetId: \(actualAssetId)")
        
        do {
            // 1. 初始化上传任务（服务端会检查是否有未完成的上传）
            let initResult = try await initUpload(
                assetId: actualAssetId,
                fileName: actualFileName,
                fileSize: actualFileSize,
                contentType: actualContentType,
                metadata: metadata
            )
            
            guard initResult.success else {
                throw UploadError.initFailed(initResult.error ?? "未知错误")
            }
            
            // 🔥 检查文件是否已存在，如果已存在则直接返回成功（不需要上传）
            if initResult.fileExists {
                print("   ✅ 文件已存在于服务器，跳过上传: \(actualFileName)")
                await updateStatus(.completed)
                await updateProgress(1.0)
                return true  // 返回 true 表示"成功"（文件已存在也视为成功）
            }
            
            let taskInfo = UploadTaskInfo(
                uploadId: initResult.uploadId,
                assetId: actualAssetId,
                fileName: actualFileName,
                fileSize: actualFileSize,
                chunkSize: initResult.chunkSize,
                totalChunks: initResult.totalChunks,
                uploadedChunks: initResult.uploadedChunks,
                isResumed: initResult.resumed
            )
            
            await updateCurrentTask(taskInfo)
            
            if initResult.resumed {
                print("   ⚡ 发现未完成的上传，继续上传...")
                print("   已上传分片: \(initResult.uploadedChunks.count)/\(initResult.totalChunks)")
            }
            
            // 2. 上传分片
            await updateStatus(.uploading)
            uploadStartTime = Date()
            bytesUploadedSinceStart = 0
            
            try await uploadChunks(
                fileURL: fileURL,
                taskInfo: taskInfo,
                baseURL: baseURL
            )
            
            if isCancelled {
                await updateStatus(.cancelled)
                return false
            }
            
            // 3. 完成上传（合并分片）
            await updateStatus(.completing)
            
            let completed = try await completeUpload(uploadId: initResult.uploadId)
            
            if completed {
                await updateStatus(.completed)
                await updateProgress(1.0)
                print("✅ 视频上传完成: \(actualFileName)")
                return true
            } else {
                throw UploadError.completeFailed
            }
            
        } catch {
            await updateStatus(.failed)
            print("❌ 视频上传失败: \(error.localizedDescription)")
            throw error
        }
    }
    
    /// 取消当前上传
    func cancel() {
        isCancelled = true
        Task {
            await updateStatus(.cancelled)
        }
    }
    
    /// 暂停当前上传
    func pause() {
        isCancelled = true
        Task {
            await updateStatus(.paused)
        }
    }
    
    // MARK: - 私有方法
    
    /// 初始化上传任务
    private func initUpload(
        assetId: String,
        fileName: String,
        fileSize: Int64,
        contentType: String,
        metadata: String?
    ) async throws -> InitResult {
        
        guard let baseURL = self.baseURL else {
            throw UploadError.notConfigured
        }
        
        let url = baseURL.appendingPathComponent("image/upload/init")
        
        var requestBody: [String: Any] = [
            "assetId": assetId,
            "fileName": fileName,
            "fileSize": fileSize,
            "contentType": contentType,
            "fileType": "video"
        ]
        
        if let metadata = metadata {
            requestBody["metadata"] = metadata
        }
        
        // 🔥 添加上传文件夹设置
        let folder = UploadSettings.shared.uploadFolder
        if !folder.isEmpty {
            requestBody["folder"] = folder
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw UploadError.serverError
        }
        
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw UploadError.invalidResponse
        }
        
        let success = json["success"] as? Bool ?? false
        let uploadId = json["uploadId"] as? String ?? ""
        let chunkSize = (json["chunkSize"] as? NSNumber)?.int64Value ?? Self.defaultChunkSize
        let totalChunks = json["totalChunks"] as? Int ?? 0
        let resumed = json["resumed"] as? Bool ?? false
        let error = json["error"] as? String
        let fileExists = json["fileExists"] as? Bool ?? false  // 🔥 解析文件是否已存在
        
        // 解析已上传的分片
        var uploadedChunks = Set<Int>()
        if let chunks = json["uploadedChunks"] as? [Int] {
            uploadedChunks = Set(chunks)
        }
        
        return InitResult(
            success: success,
            uploadId: uploadId,
            chunkSize: chunkSize,
            totalChunks: totalChunks,
            uploadedChunks: uploadedChunks,
            resumed: resumed,
            error: error,
            fileExists: fileExists
        )
    }
    
    /// 上传所有分片
    private func uploadChunks(
        fileURL: URL,
        taskInfo: UploadTaskInfo,
        baseURL: URL
    ) async throws {
        
        let fileHandle = try FileHandle(forReadingFrom: fileURL)
        defer { try? fileHandle.close() }
        
        var uploadedChunks = taskInfo.uploadedChunks
        let uploadURL = baseURL.appendingPathComponent("image/upload/chunk")
        
        for chunkIndex in 0..<taskInfo.totalChunks {
            // 检查是否取消
            if isCancelled {
                return
            }
            
            // 跳过已上传的分片
            if uploadedChunks.contains(chunkIndex) {
                print("   ⏭️ 跳过已上传分片: \(chunkIndex)/\(taskInfo.totalChunks)")
                continue
            }
            
            // 读取分片数据
            let offset = Int64(chunkIndex) * taskInfo.chunkSize
            try fileHandle.seek(toOffset: UInt64(offset))
            
            let remainingSize = taskInfo.fileSize - offset
            let currentChunkSize = min(taskInfo.chunkSize, remainingSize)
            
            guard let chunkData = try fileHandle.read(upToCount: Int(currentChunkSize)) else {
                throw UploadError.readFileFailed
            }
            
            // 上传分片（带重试）
            var retryCount = 0
            var uploaded = false
            
            while !uploaded && retryCount < Self.maxRetryCount {
                do {
                    try await uploadSingleChunk(
                        url: uploadURL,
                        uploadId: taskInfo.uploadId,
                        chunkIndex: chunkIndex,
                        chunkData: chunkData
                    )
                    uploaded = true
                    uploadedChunks.insert(chunkIndex)
                    
                    // 更新进度
                    bytesUploadedSinceStart += Int64(chunkData.count)
                    let progress = Double(uploadedChunks.count) / Double(taskInfo.totalChunks)
                    await updateProgress(progress)
                    await updateUploadedSize(Int64(uploadedChunks.count) * taskInfo.chunkSize)
                    await updateSpeed()
                    
                    print("   📦 上传分片 \(chunkIndex + 1)/\(taskInfo.totalChunks) (\(Int(progress * 100))%)")
                    
                } catch {
                    retryCount += 1
                    if retryCount < Self.maxRetryCount {
                        print("   ⚠️ 分片 \(chunkIndex) 上传失败，重试 \(retryCount)/\(Self.maxRetryCount)")
                        try await Task.sleep(nanoseconds: UInt64(Self.retryInterval * 1_000_000_000))
                    } else {
                        throw error
                    }
                }
            }
        }
    }
    
    /// 上传单个分片
    private func uploadSingleChunk(
        url: URL,
        uploadId: String,
        chunkIndex: Int,
        chunkData: Data
    ) async throws {
        
        let boundary = UUID().uuidString
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        
        var body = Data()
        
        // uploadId 字段
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"uploadId\"\r\n\r\n".data(using: .utf8)!)
        body.append("\(uploadId)\r\n".data(using: .utf8)!)
        
        // chunkIndex 字段
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"chunkIndex\"\r\n\r\n".data(using: .utf8)!)
        body.append("\(chunkIndex)\r\n".data(using: .utf8)!)
        
        // file 字段
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"chunk_\(chunkIndex).tmp\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
        body.append(chunkData)
        body.append("\r\n".data(using: .utf8)!)
        
        // 结束
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        
        request.httpBody = body
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw UploadError.chunkUploadFailed(chunkIndex)
        }
        
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let success = json["success"] as? Bool,
              success else {
            throw UploadError.chunkUploadFailed(chunkIndex)
        }
    }
    
    /// 完成上传
    private func completeUpload(uploadId: String, timestamp: Int64? = nil) async throws -> Bool {
        guard let baseURL = self.baseURL else {
            throw UploadError.notConfigured
        }
        
        let url = baseURL.appendingPathComponent("image/upload/complete")
        
        var requestBody: [String: Any] = ["uploadId": uploadId]
        if let timestamp = timestamp {
            requestBody["timestamp"] = timestamp
        }
        
        // 🔥 添加上传文件夹设置
        let folder = UploadSettings.shared.uploadFolder
        if !folder.isEmpty {
            requestBody["folder"] = folder
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw UploadError.serverError
        }
        
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let success = json["success"] as? Bool else {
            throw UploadError.invalidResponse
        }
        
        return success
    }
    
    /// 导出视频到临时文件
    private func exportVideo(asset: PHAsset, preferredFileName: String?) async throws -> (URL, String, Int64) {
        return try await withCheckedThrowingContinuation { continuation in
            let options = PHVideoRequestOptions()
            options.version = .current
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, info in
                guard let urlAsset = avAsset as? AVURLAsset else {
                    continuation.resume(throwing: UploadError.exportFailed)
                    return
                }
                
                let sourceURL = urlAsset.url
                let fileName = preferredFileName ?? sourceURL.lastPathComponent
                
                // 获取文件大小
                do {
                    let attrs = try FileManager.default.attributesOfItem(atPath: sourceURL.path)
                    let fileSize = (attrs[.size] as? Int64) ?? 0
                    
                    // 复制到临时目录
                    let tempDir = FileManager.default.temporaryDirectory
                    let tempURL = tempDir.appendingPathComponent(UUID().uuidString + "_" + fileName)
                    
                    try FileManager.default.copyItem(at: sourceURL, to: tempURL)
                    
                    continuation.resume(returning: (tempURL, fileName, fileSize))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
    
    /// 生成 assetId（用于非 PHAsset 文件）
    private func generateAssetId(from fileURL: URL) -> String {
        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
            let size = (attrs[.size] as? Int64) ?? 0
            let modDate = (attrs[.modificationDate] as? Date) ?? Date()
            let name = fileURL.lastPathComponent
            
            return "\(name)_\(size)_\(Int(modDate.timeIntervalSince1970))"
        } catch {
            return UUID().uuidString
        }
    }
    
    /// 获取 Content-Type
    private func getContentType(for fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "mov":
            return "video/quicktime"
        case "mp4":
            return "video/mp4"
        case "m4v":
            return "video/x-m4v"
        case "avi":
            return "video/x-msvideo"
        default:
            return "video/quicktime"
        }
    }
    
    /// 格式化字节大小
    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
    
    // MARK: - 状态更新（MainActor）
    
    @MainActor
    private func resetState() {
        uploadProgress = 0
        uploadSpeed = ""
        uploadedSize = ""
        totalSize = ""
        estimatedTime = ""
        status = .idle
        currentTask = nil
    }
    
    @MainActor
    private func updateStatus(_ status: UploadStatus) {
        self.status = status
    }
    
    @MainActor
    private func updateProgress(_ progress: Double) {
        self.uploadProgress = progress
    }
    
    @MainActor
    private func updateTotalSize(_ bytes: Int64) {
        self.totalSize = formatBytes(bytes)
    }
    
    @MainActor
    private func updateUploadedSize(_ bytes: Int64) {
        self.uploadedSize = formatBytes(bytes)
    }
    
    @MainActor
    private func updateCurrentTask(_ task: UploadTaskInfo) {
        self.currentTask = task
    }
    
    @MainActor
    private func updateSpeed() {
        guard let startTime = uploadStartTime else { return }
        
        let elapsed = Date().timeIntervalSince(startTime)
        guard elapsed > 0 else { return }
        
        let speedBytesPerSecond = Double(bytesUploadedSinceStart) / elapsed
        self.uploadSpeed = formatBytes(Int64(speedBytesPerSecond)) + "/s"
        
        // 估算剩余时间
        if uploadProgress > 0 && uploadProgress < 1 {
            let remainingProgress = 1.0 - uploadProgress
            let remainingBytes = Double(bytesUploadedSinceStart) / uploadProgress * remainingProgress
            let remainingSeconds = remainingBytes / speedBytesPerSecond
            
            self.estimatedTime = formatTimeInterval(remainingSeconds)
        }
    }
    
    private func formatTimeInterval(_ seconds: Double) -> String {
        if seconds < 60 {
            return "\(Int(seconds))秒"
        } else if seconds < 3600 {
            let minutes = Int(seconds) / 60
            let secs = Int(seconds) % 60
            return "\(minutes)分\(secs)秒"
        } else {
            let hours = Int(seconds) / 3600
            let minutes = (Int(seconds) % 3600) / 60
            return "\(hours)小时\(minutes)分"
        }
    }
    
    // MARK: - 错误类型
    
    enum UploadError: LocalizedError {
        case notConfigured
        case exportFailed
        case initFailed(String)
        case readFileFailed
        case chunkUploadFailed(Int)
        case completeFailed
        case serverError
        case invalidResponse
        case cancelled
        
        var errorDescription: String? {
            switch self {
            case .notConfigured:
                return "上传服务未配置"
            case .exportFailed:
                return "导出视频失败"
            case .initFailed(let msg):
                return "初始化上传失败: \(msg)"
            case .readFileFailed:
                return "读取文件失败"
            case .chunkUploadFailed(let index):
                return "分片 \(index) 上传失败"
            case .completeFailed:
                return "完成上传失败"
            case .serverError:
                return "服务器错误"
            case .invalidResponse:
                return "服务器响应无效"
            case .cancelled:
                return "上传已取消"
            }
        }
    }
}

