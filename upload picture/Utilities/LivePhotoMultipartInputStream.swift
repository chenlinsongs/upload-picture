import Foundation

// MARK: - Live Photo 流式上传（图片Data + 视频URL + 元数据JSON）
class LivePhotoMultipartInputStream: InputStream {
    private enum StreamState {
        case notOpen
        case imageHeader
        case imageData
        case videoHeader
        case videoData
        case typeField
        case metadataHeader
        case metadataData
        case footer
        case closed
    }
    
    private var state: StreamState = .notOpen
    private let imageData: Data
    private let videoURL: URL
    private let boundary: String
    private let imageFileName: String
    private let videoFileName: String
    private let metadata: Data?  // 🔑 新增：元数据JSON
    
    private var imageHeaderData: Data?
    private var videoHeaderData: Data?
    private var typeFieldData: Data?
    private var metadataHeaderData: Data?
    private var footerData: Data?
    private var videoInputStream: InputStream?
    
    private var imageHeaderPosition = 0
    private var imageDataPosition = 0
    private var videoHeaderPosition = 0
    private var typeFieldPosition = 0
    private var metadataHeaderPosition = 0
    private var metadataDataPosition = 0
    private var footerPosition = 0
    
    private var _streamStatus: Stream.Status = .notOpen
    private var _streamError: Error?
    
    // 计算总长度
    private(set) var totalLength: Int64 = 0
    
    init(imageData: Data, videoURL: URL, boundary: String, imageFileName: String, videoFileName: String, metadata: Data? = nil) {
        self.imageData = imageData
        self.videoURL = videoURL
        self.boundary = boundary
        self.imageFileName = imageFileName
        self.videoFileName = videoFileName
        self.metadata = metadata
        
        super.init(data: Data())
        
        // 准备图片部分头部
        var imageHeader = ""
        imageHeader += "--\(boundary)\r\n"
        imageHeader += "Content-Disposition: form-data; name=\"image\"; filename=\"\(imageFileName)\"\r\n"
        imageHeader += "Content-Type: image/heic\r\n\r\n"
        self.imageHeaderData = imageHeader.data(using: .utf8)
        
        // 准备视频部分头部
        var videoHeader = "\r\n"
        videoHeader += "--\(boundary)\r\n"
        videoHeader += "Content-Disposition: form-data; name=\"video\"; filename=\"\(videoFileName)\"\r\n"
        videoHeader += "Content-Type: video/quicktime\r\n\r\n"
        self.videoHeaderData = videoHeader.data(using: .utf8)
        
        // 准备类型字段
        var typeField = "\r\n"
        typeField += "--\(boundary)\r\n"
        typeField += "Content-Disposition: form-data; name=\"type\"\r\n\r\n"
        typeField += "livephoto\r\n"
        self.typeFieldData = typeField.data(using: .utf8)
        
        // 准备元数据头部（如果有）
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
        if let imageHeaderData = self.imageHeaderData,
           let videoHeaderData = self.videoHeaderData,
           let typeFieldData = self.typeFieldData,
           let footerData = self.footerData,
           let videoSize = try? FileManager.default.attributesOfItem(atPath: videoURL.path)[.size] as? Int64 {
            var length = Int64(imageHeaderData.count) + 
                        Int64(imageData.count) + 
                        Int64(videoHeaderData.count) + 
                        videoSize + 
                        Int64(typeFieldData.count) + 
                        Int64(footerData.count)
            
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
        state = .imageHeader
        _streamStatus = .open
    }
    
    override func close() {
        videoInputStream?.close()
        videoInputStream = nil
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
                    state = .videoHeader
                }
            }
        }
        
        // 读取视频头部
        if state == .videoHeader, let videoHeaderData = videoHeaderData, remainingLength > 0 {
            let bytesToRead = min(remainingLength, videoHeaderData.count - videoHeaderPosition)
            if bytesToRead > 0 {
                videoHeaderData.copyBytes(to: buffer.advanced(by: totalBytesRead), from: videoHeaderPosition..<(videoHeaderPosition + bytesToRead))
                videoHeaderPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if videoHeaderPosition >= videoHeaderData.count {
                    state = .videoData
                    // 打开视频文件输入流
                    videoInputStream = InputStream(url: videoURL)
                    videoInputStream?.open()
                }
            }
        }
        
        // 读取视频数据（流式读取）
        if state == .videoData, let videoInputStream = videoInputStream, remainingLength > 0 {
            let bytesRead = videoInputStream.read(buffer.advanced(by: totalBytesRead), maxLength: remainingLength)
            
            if bytesRead > 0 {
                totalBytesRead += bytesRead
                remainingLength -= bytesRead
            } else if bytesRead == 0 {
                // 视频读取完成
                videoInputStream.close()
                self.videoInputStream = nil
                state = .typeField
            } else {
                // 读取错误
                _streamError = videoInputStream.streamError
                return -1
            }
        }
        
        // 读取类型字段
        if state == .typeField, let typeFieldData = typeFieldData, remainingLength > 0 {
            let bytesToRead = min(remainingLength, typeFieldData.count - typeFieldPosition)
            if bytesToRead > 0 {
                typeFieldData.copyBytes(to: buffer.advanced(by: totalBytesRead), from: typeFieldPosition..<(typeFieldPosition + bytesToRead))
                typeFieldPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if typeFieldPosition >= typeFieldData.count {
                    // 如果有元数据，继续读取元数据，否则读取尾部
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


// MARK: - ✅ 已提取：LoadingFileInfo → Models/LoadingFileInfo.swift (原第1383-1401行)
