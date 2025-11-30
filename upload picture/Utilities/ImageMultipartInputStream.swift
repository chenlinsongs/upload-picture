import Foundation

// MARK: - 图片上传输入流（支持图片Data + 元数据JSON）
class ImageMultipartInputStream: InputStream {
    private enum StreamState {
        case notOpen
        case imageHeader
        case imageData
        case metadataHeader
        case metadataData
        case footer
        case closed
    }
    
    private var state: StreamState = .notOpen
    private let imageData: Data
    private let metadata: Data?
    private let boundary: String
    private let filename: String
    private let contentType: String
    
    private var imageHeaderData: Data?
    private var metadataHeaderData: Data?
    private var footerData: Data?
    
    private var imageHeaderPosition = 0
    private var imageDataPosition = 0
    private var metadataHeaderPosition = 0
    private var metadataDataPosition = 0
    private var footerPosition = 0
    
    private var _streamStatus: Stream.Status = .notOpen
    private var _streamError: Error?
    
    // 计算总长度
    private(set) var totalLength: Int64 = 0
    
    init(imageData: Data, boundary: String, filename: String, contentType: String, metadata: Data? = nil) {
        self.imageData = imageData
        self.boundary = boundary
        self.filename = filename
        self.contentType = contentType
        self.metadata = metadata
        
        super.init(data: Data())
        
        // 准备图片头部
        var imageHeader = ""
        imageHeader += "--\(boundary)\r\n"
        imageHeader += "Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n"
        imageHeader += "Content-Type: \(contentType)\r\n\r\n"
        self.imageHeaderData = imageHeader.data(using: .utf8)
        
        // 准备元数据头部（如果有）
        if metadata != nil {
            var metadataHeader = "\r\n"
            metadataHeader += "--\(boundary)\r\n"
            metadataHeader += "Content-Disposition: form-data; name=\"metadata\"\r\n"
            metadataHeader += "Content-Type: application/json\r\n\r\n"
            self.metadataHeaderData = metadataHeader.data(using: .utf8)
        }
        
        // 准备尾部
        let footer = "\r\n--\(boundary)--\r\n"
        self.footerData = footer.data(using: .utf8)
        
        // 计算总长度
        if let imageHeaderData = self.imageHeaderData,
           let footerData = self.footerData {
            var length = Int64(imageHeaderData.count) + Int64(imageData.count) + Int64(footerData.count)
            
            if let metadataHeaderData = self.metadataHeaderData,
               let metadata = self.metadata {
                length += Int64(metadataHeaderData.count) + Int64(metadata.count)
            }
            
            self.totalLength = length
        }
    }
    
    override func open() {
        guard state == .notOpen else { return }
        state = .imageHeader
        _streamStatus = .open
    }
    
    override func close() {
        state = .closed
        _streamStatus = .closed
    }
    
    override func read(_ buffer: UnsafeMutablePointer<UInt8>, maxLength: Int) -> Int {
        guard _streamStatus == .open else { return -1 }
        
        var totalBytesRead = 0
        var remainingLength = maxLength
        
        // 读取图片头部
        if state == .imageHeader, let imageHeaderData = imageHeaderData {
            let bytesToRead = min(remainingLength, imageHeaderData.count - imageHeaderPosition)
            if bytesToRead > 0 {
                imageHeaderData.copyBytes(to: buffer, from: imageHeaderPosition..<(imageHeaderPosition + bytesToRead))
                imageHeaderPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if imageHeaderPosition >= imageHeaderData.count {
                    state = .imageData
                }
            }
        }
        
        // 读取图片数据
        if state == .imageData, remainingLength > 0 {
            let bytesToRead = min(remainingLength, imageData.count - imageDataPosition)
            if bytesToRead > 0 {
                imageData.copyBytes(to: buffer.advanced(by: totalBytesRead), from: imageDataPosition..<(imageDataPosition + bytesToRead))
                imageDataPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if imageDataPosition >= imageData.count {
                    // 图片读取完成，判断是否有元数据
                    if metadataHeaderData != nil {
                        state = .metadataHeader
                    } else {
                        state = .footer
                    }
                }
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
        
        // 读取尾部
        if state == .footer, let footerData = footerData, remainingLength > 0 {
            let bytesToRead = min(remainingLength, footerData.count - footerPosition)
            if bytesToRead > 0 {
                footerData.copyBytes(to: buffer.advanced(by: totalBytesRead), from: footerPosition..<(footerPosition + bytesToRead))
                footerPosition += bytesToRead
                totalBytesRead += bytesToRead
                
                if footerPosition >= footerData.count {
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
        // 由 URLSession 管理
    }
    
    override func remove(from aRunLoop: RunLoop, forMode mode: RunLoop.Mode) {
        // 由 URLSession 管理
    }
    
    override func property(forKey key: Stream.PropertyKey) -> Any? {
        return nil
    }
    
    override func setProperty(_ property: Any?, forKey key: Stream.PropertyKey) -> Bool {
        return false
    }
}

