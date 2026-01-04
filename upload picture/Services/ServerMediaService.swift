import Foundation
import SwiftUI

/// 服务器媒体服务
class ServerMediaService {
    private let baseURL: String
    private let urlSession: URLSession
    
    // 🔥 公开属性（供断点续传使用）
    let serverIP: String
    let serverPort: String  // 保持为 String，与 ServerInfo 一致
    
    // 🔥 公开基础 URL（供 Live Photo 等功能使用）
    var baseURLString: String { baseURL }
    
    init(serverInfo: ServerInfo) {
        self.serverIP = serverInfo.ipAddress
        self.serverPort = serverInfo.port
        self.baseURL = "http://\(serverInfo.ipAddress):\(serverInfo.port)"
        
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 300
        self.urlSession = URLSession(configuration: configuration)
    }
    
    // MARK: - 根目录管理
    
    /// 获取所有媒体根目录
    func fetchMediaRoots() async throws -> [MediaRoot] {
        let url = URL(string: "\(baseURL)/image/roots")!
        
        // 🔥 打印请求信息
        print("═══════════════════════════════════════════════════════")
        print("📡 请求根目录列表")
        print("   URL: \(url.absoluteString)")
        print("   Method: GET")
        print("═══════════════════════════════════════════════════════")
        
        do {
            let (data, response) = try await urlSession.data(from: url)
            
            // 🔥 打印响应信息
            if let httpResponse = response as? HTTPURLResponse {
                print("📥 收到响应")
                print("   状态码: \(httpResponse.statusCode)")
                print("   Headers: \(httpResponse.allHeaderFields)")
            }
            
            // 🔥 打印响应体
            if let responseString = String(data: data, encoding: .utf8) {
                print("   响应体: \(responseString.prefix(2000))") // 限制长度避免日志过长
            }
            print("═══════════════════════════════════════════════════════")
            
            guard let httpResponse = response as? HTTPURLResponse,
                  httpResponse.statusCode == 200 else {
                print("❌ 请求失败: HTTP 状态码不是 200")
                throw ServiceError.invalidResponse
            }
            
            let decoder = JSONDecoder()
            let apiResponse = try decoder.decode(RootsResponse.self, from: data)
            
            guard apiResponse.success else {
                print("❌ 服务器返回错误: \(apiResponse.error ?? "Unknown error")")
                throw ServiceError.serverError(apiResponse.error ?? "Unknown error")
            }
            
            print("✅ 成功获取 \(apiResponse.data.roots.count) 个根目录")
            return apiResponse.data.roots
            
        } catch let error as DecodingError {
            print("❌ JSON 解析失败: \(error)")
            throw error
        } catch {
            print("❌ 网络请求失败: \(error.localizedDescription)")
            print("   错误详情: \(error)")
            throw error
        }
    }
    
    // MARK: - 文件浏览
    
    /// 浏览指定根目录下的路径（支持分页）
    /// - Parameters:
    ///   - rootId: 根目录ID
    ///   - path: 相对路径
    ///   - page: 页码（从0开始），-1表示返回全部
    ///   - pageSize: 每页大小
    func browseFolder(
        rootId: String,
        path: String,
        page: Int = -1,
        pageSize: Int = 50
    ) async throws -> BrowseResult {
        var components = URLComponents(
            string: "\(baseURL)/image/roots/\(rootId)/browse"
        )!
        
        var queryItems = [
            URLQueryItem(name: "path", value: path)
        ]
        
        // 添加分页参数
        if page >= 0 {
            queryItems.append(URLQueryItem(name: "page", value: String(page)))
            queryItems.append(URLQueryItem(name: "pageSize", value: String(pageSize)))
        }
        
        components.queryItems = queryItems
        
        guard let url = components.url else {
            print("❌ URL 构建失败")
            throw ServiceError.invalidResponse
        }
        
        // 🔥 打印请求信息
        print("═══════════════════════════════════════════════════════")
        print("📡 浏览文件夹")
        print("   URL: \(url.absoluteString)")
        print("   Method: GET")
        print("   rootId: \(rootId)")
        print("   path: \(path)")
        print("   page: \(page), pageSize: \(pageSize)")
        print("═══════════════════════════════════════════════════════")
        
        do {
            let (data, response) = try await urlSession.data(from: url)
            
            // 🔥 打印响应信息
            if let httpResponse = response as? HTTPURLResponse {
                print("📥 收到响应")
                print("   状态码: \(httpResponse.statusCode)")
                print("   Content-Type: \(httpResponse.value(forHTTPHeaderField: "Content-Type") ?? "未知")")
                print("   Content-Length: \(httpResponse.value(forHTTPHeaderField: "Content-Length") ?? "未知")")
            }
            
            // 🔥 打印响应体（限制长度）
            if let responseString = String(data: data, encoding: .utf8) {
                let truncated = responseString.count > 2000 ? "\(responseString.prefix(2000))... (截断)" : responseString
                print("   响应体: \(truncated)")
            } else {
                print("   响应体: (无法解码为字符串, 大小: \(data.count) bytes)")
            }
            print("═══════════════════════════════════════════════════════")
            
            guard let httpResponse = response as? HTTPURLResponse,
                  httpResponse.statusCode == 200 else {
                let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                print("❌ 请求失败: HTTP 状态码 \(statusCode)")
                throw ServiceError.invalidResponse
            }
            
            let decoder = JSONDecoder()
            let apiResponse = try decoder.decode(BrowseResponse.self, from: data)
            
            guard apiResponse.success else {
                print("❌ 服务器返回错误: \(apiResponse.error ?? "Unknown error")")
                throw ServiceError.serverError(apiResponse.error ?? "Unknown error")
            }
            
            print("✅ 成功获取文件列表: \(apiResponse.data.items.count) 个项目")
            return apiResponse.data
            
        } catch let error as DecodingError {
            print("❌ JSON 解析失败:")
            switch error {
            case .keyNotFound(let key, let context):
                print("   缺少键: \(key.stringValue)")
                print("   路径: \(context.codingPath.map { $0.stringValue }.joined(separator: " -> "))")
            case .typeMismatch(let type, let context):
                print("   类型不匹配: 期望 \(type)")
                print("   路径: \(context.codingPath.map { $0.stringValue }.joined(separator: " -> "))")
            case .valueNotFound(let type, let context):
                print("   值为空: \(type)")
                print("   路径: \(context.codingPath.map { $0.stringValue }.joined(separator: " -> "))")
            case .dataCorrupted(let context):
                print("   数据损坏: \(context.debugDescription)")
            @unknown default:
                print("   未知解析错误: \(error)")
            }
            throw error
        } catch {
            print("❌ 网络请求失败: \(error.localizedDescription)")
            print("   错误类型: \(type(of: error))")
            print("   错误详情: \(error)")
            throw error
        }
    }
    
    // MARK: - 图片加载
    
    /// 加载缩略图
    func loadThumbnail(
        rootId: String,
        fileId: String
    ) async throws -> Data {
        // 使用查询参数方式（与服务端@RequestParam匹配）
        guard let encodedFileId = fileId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            throw ServiceError.invalidResponse
        }
        
        let url = URL(
            string: "\(baseURL)/image/thumbnail?rootId=\(rootId)&fileId=\(encodedFileId)"
        )!
        
        print("🔍 请求缩略图: \(url.absoluteString)")
        let (data, response) = try await urlSession.data(from: url)
        
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            print("❌ 缩略图请求失败: HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
            throw ServiceError.invalidResponse
        }
        
        print("✅ 缩略图加载成功，大小: \(data.count) bytes")
        return data
    }
    
    /// 下载原图/视频（带进度和详细信息）
    func downloadFile(
        rootId: String,
        fileId: String,
        progressHandler: @escaping (Double) -> Void = { _ in },
        detailHandler: @escaping (Int64, Int64, Double) -> Void = { _, _, _ in }
    ) async throws -> Data {
        // 使用查询参数方式（与服务端@RequestParam匹配）
        guard let encodedFileId = fileId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            throw ServiceError.invalidResponse
        }
        
        let url = URL(
            string: "\(baseURL)/image/download?rootId=\(rootId)&fileId=\(encodedFileId)"
        )!
        
        print("🔍 请求下载文件: \(url.absoluteString)")
        
        // 创建下载任务以获取进度
        return try await withCheckedThrowingContinuation { continuation in
            let delegate = DownloadDelegate(
                progressHandler: progressHandler,
                detailHandler: detailHandler,
                continuation: continuation
            )
            let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
            let task = session.downloadTask(with: url)
            delegate.task = task
            task.resume()
        }
    }
}

// MARK: - 下载进度委托
class DownloadDelegate: NSObject, URLSessionDownloadDelegate {
    let progressHandler: (Double) -> Void
    let detailHandler: (Int64, Int64, Double) -> Void
    let continuation: CheckedContinuation<Data, Error>
    weak var task: URLSessionDownloadTask?
    
    private var startTime: Date?
    private var lastUpdateTime: Date?
    private var lastBytesWritten: Int64 = 0
    
    init(
        progressHandler: @escaping (Double) -> Void,
        detailHandler: @escaping (Int64, Int64, Double) -> Void,
        continuation: CheckedContinuation<Data, Error>
    ) {
        self.progressHandler = progressHandler
        self.detailHandler = detailHandler
        self.continuation = continuation
        self.startTime = Date()
        self.lastUpdateTime = Date()
    }
    
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        
        // 计算下载速率
        let now = Date()
        let timeSinceStart = now.timeIntervalSince(startTime ?? now)
        let speed = timeSinceStart > 0 ? Double(totalBytesWritten) / timeSinceStart : 0
        
        DispatchQueue.main.async {
            self.progressHandler(progress)
            self.detailHandler(totalBytesWritten, totalBytesExpectedToWrite, speed)
        }
        
        lastUpdateTime = now
        lastBytesWritten = totalBytesWritten
    }
    
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            let data = try Data(contentsOf: location)
            
            guard let httpResponse = downloadTask.response as? HTTPURLResponse,
                  httpResponse.statusCode == 200 else {
                continuation.resume(throwing: ServiceError.invalidResponse)
                return
            }
            
            print("✅ 文件下载成功，大小: \(data.count) bytes")
            continuation.resume(returning: data)
        } catch {
            continuation.resume(throwing: error)
        }
    }
    
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            print("❌ 文件下载失败: \(error.localizedDescription)")
            continuation.resume(throwing: error)
        }
    }
}


// MARK: - 响应模型

struct RootsResponse: Codable {
    let success: Bool
    let error: String?
    let data: RootsData
}

struct RootsData: Codable {
    let roots: [MediaRoot]
}

struct BrowseResponse: Codable {
    let success: Bool
    let error: String?
    let data: BrowseResult
}

struct BrowseResult: Codable {
    let rootId: String
    let rootName: String
    let currentPath: String
    let parentPath: String?
    let isRoot: Bool
    let items: [FileSystemItem]
    
    // 分页信息
    let totalItems: Int?
    let totalPages: Int?
    let currentPage: Int?
    let pageSize: Int?
    let hasMore: Bool?
}

// MARK: - 错误类型

enum ServiceError: LocalizedError {
    case invalidResponse
    case serverError(String)
    case networkError
    
    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "服务器响应无效"
        case .serverError(let message):
            return message
        case .networkError:
            return "网络连接失败"
        }
    }
}

