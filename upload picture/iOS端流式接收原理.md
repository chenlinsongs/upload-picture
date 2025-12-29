# iOS 端流式接收原理

## 问题：为什么服务端流式传输，iOS 端不会内存溢出？

好问题！虽然服务端使用流式传输（8KB 缓冲区），但 iOS 端在接收 2GB 数据时也不会内存溢出。这是因为 **URLSession 也是流式接收的**。

## URLSession 的流式接收机制

### 1. URLSession 不会一次性接收所有数据

```swift
// 创建下载任务
let task = session.downloadTask(with: url)
task.resume()

// URLSession 内部行为：
// 1. 接收服务器发送的数据（如 8KB）
// 2. 立即写入临时文件
// 3. 清空接收缓冲区
// 4. 继续接收下一块数据
// 5. 循环直到完成
```

**关键点：**
- ✅ URLSession 边接收边写入临时文件
- ✅ 不会在内存中保存完整文件
- ✅ 内存占用很小（几十 KB 的接收缓冲区）

### 2. 数据流向

```
服务器                      iOS 设备
  │                          │
  │ ① 发送 8KB               │
  │ ─────────────────────>   │
  │                          │ ② 接收到 8KB
  │                          │ ③ 写入临时文件
  │                          │    /tmp/CFNetworkDownload_xyz.tmp
  │                          │ ④ 清空接收缓冲区
  │                          │
  │ ⑤ 发送下一个 8KB          │
  │ ─────────────────────>   │
  │                          │ ⑥ 接收到 8KB
  │                          │ ⑦ 追加到临时文件
  │                          │ ⑧ 清空接收缓冲区
  │                          │
  │ ... 循环 262,144 次 ...  │
  │                          │
  │ ⑨ 发送完成               │
  │ ─────────────────────>   │
  │                          │ ⑩ 临时文件完整（2GB）
```

### 3. 临时文件机制

**下载过程：**
```
开始下载
    ↓
创建临时文件：/tmp/CFNetworkDownload_xyz.tmp
    ↓
接收第一个数据块（如 8KB）
    ↓
写入临时文件（文件大小：8KB）
    ↓
接收第二个数据块（8KB）
    ↓
追加到临时文件（文件大小：16KB）
    ↓
... 循环 ...
    ↓
接收完成（文件大小：2GB）
    ↓
移动到最终位置或保存到相册
```

**内存占用：**
```
接收缓冲区：~32KB（系统管理）
临时文件：磁盘存储（不占用内存）
总内存占用：< 1MB
```

### 4. URLSessionDownloadDelegate 回调

```swift
func urlSession(_ session: URLSession, 
               downloadTask: URLSessionDownloadTask,
               didWriteData bytesWritten: Int64,
               totalBytesWritten: Int64,
               totalBytesExpectedToWrite: Int64) {
    
    // 这个回调会被频繁触发（每次写入临时文件后）
    
    // bytesWritten: 本次写入的字节数（如 8KB）
    // totalBytesWritten: 累计写入的字节数（如 512MB）
    // totalBytesExpectedToWrite: 总大小（如 2GB）
    
    let progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
    print("进度：\(Int(progress * 100))%")
}

func urlSession(_ session: URLSession, 
               downloadTask: URLSessionDownloadTask,
               didFinishDownloadingTo location: URL) {
    
    // 下载完成，location 是临时文件路径
    // 临时文件大小：2GB（在磁盘上）
    // 内存占用：仍然只有几十 KB
    
    // 移动文件到最终位置
    try? FileManager.default.moveItem(at: location, to: finalURL)
}
```

## 完整的数据流程

### 场景：下载 2GB 视频（断点续传，已下载 512MB）

#### 第 1 步：客户端发送 Range 请求

```swift
// URLSession 自动构建请求
GET /image/download?rootId=xxx&fileId=yyy HTTP/1.1
Range: bytes=536870912-
If-Range: "abc-123-def"
```

#### 第 2 步：服务器流式传输

```java
// 服务端代码
RandomAccessFile raf = new RandomAccessFile(file, "r");
raf.seek(536870912);  // 跳到 512MB

byte[] buffer = new byte[8192];  // 8KB 缓冲区
long remaining = 1610612736;     // 剩余 1.5GB

while (remaining > 0) {
    int bytesRead = raf.read(buffer, 0, 8192);  // 读取 8KB
    outputStream.write(buffer, 0, bytesRead);   // 发送 8KB
    remaining -= bytesRead;
}
```

**服务端内存占用：** 8KB（buffer）

#### 第 3 步：网络传输

```
服务器发送：8KB → 8KB → 8KB → ... (循环 192,000 次)
网络传输：TCP 数据包（每个几 KB）
```

#### 第 4 步：iOS 端接收

```swift
// URLSession 内部行为（自动）
接收 TCP 数据包
    ↓
写入接收缓冲区（~32KB）
    ↓
当缓冲区有数据时
    ↓
写入临时文件：
/tmp/CFNetworkDownload_xyz.tmp
    ↓
清空接收缓冲区
    ↓
触发 didWriteData 回调
    ↓
继续接收下一批数据
```

**iOS 端内存占用：** < 1MB

#### 第 5 步：下载完成

```swift
func urlSession(_ session: URLSession, 
               downloadTask: URLSessionDownloadTask,
               didFinishDownloadingTo location: URL) {
    
    // location: /tmp/CFNetworkDownload_xyz.tmp
    // 文件大小：1.5GB（在磁盘上）
    
    // 移动到最终位置
    let finalURL = getDocumentsDirectory().appendingPathComponent("video.mp4")
    try? FileManager.default.moveItem(at: location, to: finalURL)
    
    // 或保存到相册
    saveToPhotoLibrary(fileURL: location)
}
```

## 内存占用对比

### 下载 2GB 文件（剩余 1.5GB）

| 组件 | 传统方式（一次性读取） | 流式传输 |
|------|---------------------|---------|
| **服务端** | 1.5GB 内存 💥 | 8KB 内存 ✅ |
| **网络** | 1.5GB 传输 | 1.5GB 传输（分块） |
| **iOS 端** | 1.5GB 内存 💥 | < 1MB 内存 ✅ |
| **总内存** | 3GB | < 1MB |

### 10 个用户并发下载（每个 1.5GB）

| 组件 | 传统方式 | 流式传输 |
|------|---------|---------|
| **服务端** | 15GB 💥 | 80KB ✅ |
| **iOS 端（10台设备）** | 每台 1.5GB | 每台 < 1MB |
| **服务器是否崩溃** | 是 💥 | 否 ✅ |

## URLSession 的缓冲机制

### 1. 接收缓冲区

```
URLSession 维护一个接收缓冲区（通常 32-64KB）

网络数据包到达 → 写入接收缓冲区 → 写入临时文件 → 清空缓冲区
```

**配置：**
```swift
let config = URLSessionConfiguration.default
config.httpMaximumConnectionsPerHost = 6  // 并发连接数
// URLSession 会自动管理缓冲区大小
```

### 2. 写入临时文件的时机

```swift
// URLSession 内部逻辑（简化）
while (downloading) {
    // 接收数据到缓冲区
    receivedData = receiveFromNetwork()  // 如 8KB
    
    // 立即写入临时文件
    writeToTempFile(receivedData)
    
    // 更新进度
    totalBytesWritten += receivedData.count
    
    // 触发回调
    delegate.didWriteData(bytesWritten: receivedData.count,
                         totalBytesWritten: totalBytesWritten,
                         totalBytesExpectedToWrite: expectedSize)
    
    // 缓冲区被清空，可以接收下一批数据
}
```

### 3. 临时文件路径

```swift
// 下载任务的临时文件
/private/var/mobile/Containers/Data/Application/{UUID}/tmp/CFNetworkDownload_abc123.tmp

// 这是一个真实的文件，保存在磁盘上
// 不占用应用的内存
```

**验证：**
```swift
func urlSession(_ session: URLSession, 
               downloadTask: URLSessionDownloadTask,
               didFinishDownloadingTo location: URL) {
    
    // 检查文件大小
    let attributes = try? FileManager.default.attributesOfItem(atPath: location.path)
    let fileSize = attributes?[.size] as? Int64
    
    print("临时文件路径：\(location)")
    print("文件大小：\(fileSize ?? 0) bytes")  // 2GB
    
    // 检查内存占用（很小）
    let memoryUsage = getMemoryUsage()
    print("内存占用：\(memoryUsage) MB")  // < 50 MB
}
```

## 为什么需要临时文件？

### 问题：能否直接保存到内存？

**❌ 不可行：**
```swift
// 如果保存到内存
var receivedData = Data()  // 初始 0 byte

while downloading {
    let chunk = receiveFromNetwork()  // 接收 8KB
    receivedData.append(chunk)        // 追加到内存
}

// 下载 2GB 后：
// receivedData 大小：2GB
// 内存占用：2GB 💥 内存溢出
```

**✅ 使用临时文件：**
```swift
// 创建临时文件
let tempFile = FileHandle(forWritingAtPath: tempFilePath)

while downloading {
    let chunk = receiveFromNetwork()  // 接收 8KB
    tempFile.write(chunk)             // 写入磁盘
}

// 下载 2GB 后：
// 磁盘占用：2GB
// 内存占用：< 1MB ✅
```

### 临时文件 vs 内存

| 特性 | 临时文件 | 内存 |
|------|---------|------|
| **大小限制** | 受磁盘空间限制（GB 级） | 受内存限制（MB 级） |
| **速度** | 较慢（磁盘 I/O） | 很快 |
| **适用场景** | 大文件下载 | 小数据处理 |
| **App 退出** | 文件保留 | 数据丢失 |
| **成本** | 低（磁盘便宜） | 高（内存贵） |

## URLSession 的优化

### 1. 自动限流

```swift
// URLSession 会根据网络状况自动调整接收速率
// 避免接收缓冲区溢出

if (receiveBufferFull) {
    slowDownReceiving()  // 降低接收速率
} else {
    normalReceiving()    // 正常接收
}
```

### 2. 并发控制

```swift
let config = URLSessionConfiguration.default
config.httpMaximumConnectionsPerHost = 6

// 同时最多 6 个连接到同一主机
// 避免占用过多资源
```

### 3. 超时处理

```swift
config.timeoutIntervalForRequest = 60      // 单个请求超时
config.timeoutIntervalForResource = 3600   // 整个资源超时（1小时）

// 长时间无数据 → 自动超时
// 避免资源泄漏
```

## 断点续传时的内存管理

### 暂停时

```swift
downloadTask.cancel { resumeDataOrNil in
    if let resumeData = resumeDataOrNil {
        // resumeData 很小（几 KB）
        // 包含临时文件路径和已下载字节数
        
        // 保存到磁盘
        try? resumeData.write(to: resumeDataFile)
        
        // 临时文件保留
        // /tmp/CFNetworkDownload_xyz.tmp (512MB)
    }
}

// 内存占用：< 1MB（resumeData 很小）
// 磁盘占用：512MB（临时文件）
```

### 恢复时

```swift
let resumeData = try? Data(contentsOf: resumeDataFile)
let task = session.downloadTask(withResumeData: resumeData)
task.resume()

// URLSession 内部：
// 1. 解析 resumeData（几 KB）
// 2. 打开临时文件（512MB）
// 3. 从第 512MB 位置继续接收
// 4. 追加到临时文件

// 内存占用：仍然 < 1MB
// 磁盘占用：512MB → 2GB（临时文件增长）
```

## 实战建议

### 1. 不要尝试读取完整文件到内存

```swift
// ❌ 错误：读取 2GB 文件到内存
func saveToPhotoLibrary(fileURL: URL) {
    let data = try? Data(contentsOf: fileURL)  // 💥 2GB 内存
    // 保存到相册...
}

// ✅ 正确：直接使用文件 URL
func saveToPhotoLibrary(fileURL: URL) {
    PHPhotoLibrary.shared().performChanges {
        PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: fileURL)
    }
    // 系统会自动处理大文件
}
```

### 2. 及时清理临时文件

```swift
func urlSession(_ session: URLSession, 
               downloadTask: URLSessionDownloadTask,
               didFinishDownloadingTo location: URL) {
    
    // 保存或移动文件
    saveFile(from: location)
    
    // ✅ 清理临时文件
    try? FileManager.default.removeItem(at: location)
}
```

### 3. 监控磁盘空间

```swift
func checkDiskSpace() -> Bool {
    let fileURL = URL(fileURLWithPath: NSHomeDirectory())
    let values = try? fileURL.resourceValues(forKeys: [.volumeAvailableCapacityKey])
    let availableSpace = values?.volumeAvailableCapacity ?? 0
    
    // 至少保留 1GB 空间
    return availableSpace > 1024 * 1024 * 1024
}

func startDownload() {
    guard checkDiskSpace() else {
        showAlert("磁盘空间不足")
        return
    }
    
    // 开始下载
}
```

## 总结

### 流式传输的完整链路

```
服务器                网络               iOS 设备
  │                    │                   │
  │ ① 分块读取（8KB）   │                   │
  │    ↓                │                   │
  │ ② 发送              │                   │
  │ ─────────────────> │                   │
  │                    │ ③ TCP 传输         │
  │                    │ ─────────────────> │
  │                    │                   │ ④ 接收到接收缓冲区
  │                    │                   │    ↓
  │                    │                   │ ⑤ 写入临时文件
  │                    │                   │    /tmp/xxx.tmp
  │                    │                   │    ↓
  │                    │                   │ ⑥ 清空接收缓冲区
  │                    │                   │
  │ ⑦ 继续发送下一块     │                   │
  │ ─────────────────> │ ─────────────────> │
  │                    │                   │
  ... 循环 ...         ...                 ...
```

### 关键要点

1. **服务端流式传输**
   - 8KB 缓冲区
   - 边读边发
   - 内存占用：8KB

2. **URLSession 流式接收**
   - ~32KB 接收缓冲区
   - 边收边写临时文件
   - 内存占用：< 1MB

3. **临时文件机制**
   - 保存在磁盘，不占内存
   - 支持任意大小
   - 支持断点续传

4. **整体优势**
   - 内存效率极高
   - 支持超大文件
   - 并发性能好
   - 用户体验佳

**结论：** 流式传输是服务端和客户端的完美配合，确保整个链路都不会出现内存问题！🎯



