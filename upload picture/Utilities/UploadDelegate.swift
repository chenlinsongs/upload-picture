import Foundation

// MARK: - 上传进度代理
class UploadDelegate: NSObject, URLSessionTaskDelegate {
    var progressHandler: ((Double, Int64, Int64, Double) -> Void)?
    var startTime: Date?
    
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        if startTime == nil {
            startTime = Date()
        }
        
        let progress = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        let elapsedTime = Date().timeIntervalSince(startTime ?? Date())
        
        DispatchQueue.main.async {
            self.progressHandler?(progress, totalBytesSent, totalBytesExpectedToSend, elapsedTime)
        }
    }
}





