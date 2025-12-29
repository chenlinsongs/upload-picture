import Foundation

// MARK: - 异步信号量（控制并发数）
actor AsyncSemaphore {
    private var count: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []
    
    init(value: Int) {
        self.count = value
    }
    
    func wait() async {
        count -= 1
        if count >= 0 {
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }
    
    func signal() {
        count += 1
        if !waiters.isEmpty {
            let continuation = waiters.removeFirst()
            continuation.resume()
        }
    }
}





