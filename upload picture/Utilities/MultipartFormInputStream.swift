import Foundation

// MARK: - 流式上传 MultipartForm 输入流（支持元数据）
class MultipartFormInputStream: InputStream {
    private enum StreamState {
        case notOpen
        case header
        case fileData
        case metadataHeader
        case metadataData
        case footer
        case closed
    }
    
    private var state: StreamState = .notOpen
    private let fileURL: URL
    private let boundary: String
    private let filename: String
    private let contentType: String
    private let metadata: Data?  // 🔑 新增：元数据JSON
    
    private var headerData: Data?
    private var metadataHeaderData: Data?
    private var footerData: Data?
    private var fileInputStream: InputStream?
    
    private var headerPosition = 0
    private var metadataHeaderPosition = 0
    private var metadataDataPosition = 0
    private var footerPosition = 0
    
    private var _streamStatus: Stream.Status = .notOpen
    private var _streamError: Error?
    
    // 计算总长度
    private(set) var totalLength: Int64 = 0
    
    init(fileURL: URL, boundary: String, filename: String, contentType: String, metadata: Data? = nil) {
        self.fileURL = fileURL
        self.boundary = boundary
        self.filename = filename
        self.contentType = contentType
        self.metadata = metadata
        
        super.init(data: Data())
        
        // 准备文件头部数据
        var header = ""
        header += "--\(boundary)\r\n"
        header += "Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n"
        header += "Content-Type: \(contentType)\r\n\r\n"
        self.headerData = header.data(using: .utf8)
        
        // 准备元数据头部（如果有元数据）
        if metadata != nil {
            var metadataHeader = "\r\n"
            metadataHeader += "--\(boundary)\r\n"
            metadataHeader += "Content-Disposition: form-data; name=\"metadata\"\r\n"
            metadataHeader += "Content-Type: application/json\r\n\r\n"
            self.metadataHeaderData = metadataHeader.data(using: .utf8)
        }
        
        // 准备尾部数据
        let footer = "\r\n--\(boundary)--\r\n"
        self.footerData = footer.data(using: .utf8)
        
        // 计算总长度
        if let headerData = self.headerData,
           let footerData = self.footerData,
           let fileSize = try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int64 {
            var length = Int64(headerData.count) + fileSize + Int64(footerData.count)
            
            // 如果有元数据，加上元数据的长度
            if let metadataHeaderData = self.metadataHeaderData,
               let metadata = self.metadata {
                length += Int64(metadataHeaderData.count) + Int64(metadata.count)
            }
            
            self.totalLength = length
        }
    }
    
    override func open() {
        guard state == .notOpen else { return }
        state = .header
        _streamStatus = .open
    }
    
    override func close() {
        fileInputStream?.close()
        fileInputStream = nil
        state = .closed
        _streamStatus = .closed
    }
    
    override func read(_ buffer: UnsafeMutablePointer<UInt8>, maxLength: Int) -> Int {
        guard _streamStatus == .open else { return -1 }
        
        var totalBytesRead = 0
        var remainingLength = maxLength
        
        // 读取头部数据
        if state == .header, let headerData = headerData {
            let bytesToRead = min(remainingLength, headerData.count - headerPosition)
            if bytesToRead > 0 {
                headerData.copyBytes(to: buffer, from: headerPosition..<(headerPosition + bytesToRead))
                headerPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if headerPosition >= headerData.count {
                    // 头部读取完成，开始读取文件
                    state = .fileData
                    headerPosition = 0
                    
                    // 打开文件输入流
                    fileInputStream = InputStream(url: fileURL)
                    fileInputStream?.open()
                }
            }
        }
        
        // 读取文件数据（分块读取，避免一次性加载整个文件）
        if state == .fileData, let fileInputStream = fileInputStream, remainingLength > 0 {
            let bytesRead = fileInputStream.read(buffer.advanced(by: totalBytesRead), maxLength: remainingLength)
            
            if bytesRead > 0 {
                totalBytesRead += bytesRead
                remainingLength -= bytesRead
            } else if bytesRead == 0 {
                // 文件读取完成
                fileInputStream.close()
                self.fileInputStream = nil
                
                // 如果有元数据，继续读取元数据，否则读取尾部
                if metadataHeaderData != nil {
                    state = .metadataHeader
                } else {
                    state = .footer
                }
            } else {
                // 读取错误
                _streamError = fileInputStream.streamError
                return -1
            }
        }
        
        // 读取元数据头部
        if state == .metadataHeader, let metadataHeaderData = metadataHeaderData, remainingLength > 0 {
            let bytesToRead = min(remainingLength, metadataHeaderData.count - metadataHeaderPosition)
            if bytesToRead > 0 {
                metadataHeaderData.copyBytes(to: buffer.advanced(by: totalBytesRead), from: metadataHeaderPosition..<(metadataHeaderPosition + bytesToRead))
                metadataHeaderPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if metadataHeaderPosition >= metadataHeaderData.count {
                    state = .metadataData
                }
            }
        }
        
        // 读取元数据内容
        if state == .metadataData, let metadata = metadata, remainingLength > 0 {
            let bytesToRead = min(remainingLength, metadata.count - metadataDataPosition)
            if bytesToRead > 0 {
                metadata.copyBytes(to: buffer.advanced(by: totalBytesRead), from: metadataDataPosition..<(metadataDataPosition + bytesToRead))
                metadataDataPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if metadataDataPosition >= metadata.count {
                    state = .footer
                }
            }
        }
        
        // 读取尾部数据
        if state == .footer, let footerData = footerData, remainingLength > 0 {
            let bytesToRead = min(remainingLength, footerData.count - footerPosition)
            if bytesToRead > 0 {
                footerData.copyBytes(to: buffer.advanced(by: totalBytesRead), from: footerPosition..<(footerPosition + bytesToRead))
                footerPosition += bytesToRead
                totalBytesRead += bytesToRead
                
                if footerPosition >= footerData.count {
                    // 所有数据读取完成
                    state = .closed
                    _streamStatus = .atEnd
                }
            }
        }
        
        return totalBytesRead
    }
    
    override func getBuffer(_ buffer: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>, length len: UnsafeMutablePointer<Int>) -> Bool {
        return false
    }
    
    override var hasBytesAvailable: Bool {
        return _streamStatus == .open && state != .closed
    }
    
    override var streamStatus: Stream.Status {
        return _streamStatus
    }
    
    override var streamError: Error? {
        return _streamError
    }
    
    // MARK: - Stream 抽象方法实现（必需）
    private weak var _delegate: StreamDelegate?
    
    override var delegate: StreamDelegate? {
        get {
            return _delegate
        }
        set {
            _delegate = newValue
        }
    }
    
    override func schedule(in aRunLoop: RunLoop, forMode mode: RunLoop.Mode) {
        // 流式上传通常由 URLSession 管理，不需要手动调度到 RunLoop
    }
    
    override func remove(from aRunLoop: RunLoop, forMode mode: RunLoop.Mode) {
        // 流式上传通常由 URLSession 管理，不需要手动从 RunLoop 移除
    }
    
    override func property(forKey key: Stream.PropertyKey) -> Any? {
        return nil
    }
    
    override func setProperty(_ property: Any?, forKey key: Stream.PropertyKey) -> Bool {
        return false
    }
}
