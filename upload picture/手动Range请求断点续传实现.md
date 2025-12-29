# 手动 Range 请求断点续传实现

## 问题分析

### 当前问题

从日志可以看出以下关键问题:

1. **没有 resumeData**
   ```
   ⚠️ resumeData 不存在或已失效,需要重新下载
   ⚠️ 无 resumeData(下载刚开始),标记为暂停
   ```

2. **进度跳回 0%**
   ```
   🔄 初始化本地进度: 35%, 8115276/22658738 bytes  ✅ 恢复成功
   📡 下载状态变化: downloading
   📊 下载进度: 0%  ❌ 被覆盖为0%
   ```

3. **进度倒退**
   - 第二次保存: 35% (8115276 bytes)
   - 第三次保存: 26% (6069532 bytes)

### 根本原因

**iOS 的 `resumeData` 机制不可靠:**

1. **生成条件严格**: `cancel(byProducingResumeData:)` 只在以下情况返回非 nil:
   - 下载已经开始接收数据
   - 临时文件已经被创建和写入
   - 服务器支持断点续传(返回了正确的 headers)

2. **用户快速关闭预览**: 如果下载刚开始就被取消,iOS 还没来得及写入临时文件,就不会生成 `resumeData`

3. **全新下载任务覆盖进度**: 没有 `resumeData` 时,只能创建全新的 `URLSessionDownloadTask`,它的进度回调会从 0% 开始,覆盖我们手动恢复的进度值

## 解决方案:手动 Range 请求

### 核心思路

不再依赖 iOS 的 `resumeData`,改用手动控制:

1. **使用 `URLSessionDataTask`** (而不是 `URLSessionDownloadTask`)
2. **手动添加 HTTP Range 请求头**: `Range: bytes=已下载字节-`
3. **手动管理下载的数据和临时文件**
4. **精确追踪已下载字节数**

### 优势

1. **完全控制**: 我们自己管理下载状态,不依赖iOS的黑盒机制
2. **立即生效**: 即使下载只进行了1秒,我们也能准确知道下载了多少字节
3. **进度准确**: 不会出现进度跳回0%的问题
4. **跨会话持久化**: 只要保存了已下载字节数,就能恢复

### 实现步骤

#### 1. 下载数据存储

```swift
// 为每个下载任务创建唯一的临时文件
private func tempFileURL(for taskId: String) -> URL {
    let tempDir = FileManager.default.temporaryDirectory
    return tempDir.appendingPathComponent("\(taskId).tmp")
}
```

#### 2. 创建 Range 请求

```swift
func startDownload(...) {
    // 检查是否有已下载的数据
    let tempFile = tempFileURL(for: taskId)
    let alreadyDownloadedBytes = (try? FileManager.default.attributesOfItem(atPath: tempFile.path)[.size] as? Int64) ?? 0
    
    // 创建请求
    var request = URLRequest(url: url)
    if alreadyDownloadedBytes > 0 {
        // 断点续传:从已下载的位置继续
        request.setValue("bytes=\(alreadyDownloadedBytes)-", forHTTPHeaderField: "Range")
        print("📥 断点续传: 从 \(alreadyDownloadedBytes) bytes 继续下载")
    }
    
    // 使用 DataTask (不是 DownloadTask!)
    let dataTask = session.dataTask(with: request)
    task.dataTask = dataTask
    dataTask.resume()
}
```

#### 3. 接收数据并写入文件

```swift
func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    guard let taskId = dataTask.taskDescription,
          let task = activeTasks[taskId] else { return }
    
    // 追加写入临时文件
    let fileURL = tempFileURL(for: taskId)
    
    if let fileHandle = try? FileHandle(forWritingTo: fileURL) {
        fileHandle.seekToEndOfFile()
        fileHandle.write(data)
        fileHandle.closeFile()
    } else {
        // 文件不存在,创建它
        try? data.write(to: fileURL)
    }
    
    // 更新进度
    let totalDownloaded = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int64) ?? 0
    task.updateProgress(totalBytesWritten: totalDownloaded, totalBytesExpected: task.totalBytes)
}
```

#### 4. 获取文件总大小

```swift
func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, 
                didReceive response: URLResponse, 
                completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
    
    guard let taskId = dataTask.taskDescription,
          let task = activeTasks[taskId],
          let httpResponse = response as? HTTPURLResponse else {
        completionHandler(.cancel)
        return
    }
    
    // 获取文件总大小
    let contentLength = httpResponse.expectedContentLength
    let alreadyDownloaded = (try? FileManager.default.attributesOfItem(
        atPath: tempFileURL(for: taskId).path
    )[.size] as? Int64) ?? 0
    
    // 如果是 Range 响应 (206 Partial Content)
    if httpResponse.statusCode == 206 {
        // Content-Range: bytes 8115276-22658737/22658738
        if let contentRange = httpResponse.value(forHTTPHeaderField: "Content-Range"),
           let totalBytes = contentRange.components(separatedBy: "/").last,
           let total = Int64(totalBytes) {
            task.totalBytes = total
        }
    } else {
        task.totalBytes = contentLength + alreadyDownloaded
    }
    
    completionHandler(.allow)
}
```

#### 5. 暂停下载

```swift
func pauseDownload(task: ResumableDownloadTask) {
    // 直接取消,不需要 resumeData
    task.dataTask?.cancel()
    
    // 保存当前进度
    let tempFile = tempFileURL(for: task.id)
    let downloadedBytes = (try? FileManager.default.attributesOfItem(
        atPath: tempFile.path
    )[.size] as? Int64) ?? 0
    
    task.downloadedBytes = downloadedBytes
    task.state = .paused
    
    // 保存任务信息(包含已下载字节数)
    saveTaskInfo(task)
    
    print("⏸ 暂停下载: \(task.fileName) (已下载: \(downloadedBytes) bytes)")
}
```

#### 6. 恢复下载

```swift
func resumeDownload(task: ResumableDownloadTask) {
    // 检查临时文件
    let tempFile = tempFileURL(for: task.id)
    let alreadyDownloaded = (try? FileManager.default.attributesOfItem(
        atPath: tempFile.path
    )[.size] as? Int64) ?? 0
    
    // 创建 Range 请求
    var request = URLRequest(url: task.url)
    if alreadyDownloaded > 0 {
        request.setValue("bytes=\(alreadyDownloaded)-", forHTTPHeaderField: "Range")
        print("▶️ 恢复下载: \(task.fileName) 从 \(alreadyDownloaded) bytes")
    }
    
    let dataTask = session.dataTask(with: request)
    task.dataTask = dataTask
    dataTask.taskDescription = task.id
    dataTask.resume()
    task.state = .downloading
}
```

## 关键改进点

### 1. 进度永不重置

- 临时文件的大小就是已下载的字节数
- 即使 App 崩溃,临时文件仍然存在
- 恢复时直接读取文件大小

### 2. 立即生效

- 不需要等待 iOS 生成 `resumeData`
- 每次写入数据后,文件大小立即更新
- 随时可以暂停和恢复

### 3. 跨会话持久化

```swift
// 保存任务信息
{
    "taskId": "bd181d7f040849db__videos_xxx.mp4",
    "downloadedBytes": 8115276,  // 从临时文件大小获取
    "totalBytes": 22658738,
    "progress": 0.35
}

// 恢复时
1. 读取任务信息
2. 检查临时文件是否存在
3. 验证文件大小与保存的 downloadedBytes 一致
4. 创建 Range 请求继续下载
```

### 4. 错误处理

```swift
// 验证数据一致性
let savedBytes = taskInfo.downloadedBytes
let fileBytes = (try? FileManager.default.attributesOfItem(
    atPath: tempFile.path
)[.size] as? Int64) ?? 0

if fileBytes != savedBytes {
    print("⚠️ 数据不一致: saved=\(savedBytes), file=\(fileBytes)")
    // 以文件实际大小为准
    task.downloadedBytes = fileBytes
}
```

## 与服务器的交互

服务器端代码已经支持 Range 请求(之前的修改):

```java
// 客户端请求
GET /image/download?rootId=xxx&fileId=xxx
Range: bytes=8115276-

// 服务器响应
HTTP/1.1 206 Partial Content
Content-Range: bytes 8115276-22658737/22658738
Content-Length: 14543462
Accept-Ranges: bytes

// 服务器使用 RandomAccessFile.seek() 跳到指定位置
raf.seek(8115276);
// 然后流式传输剩余数据
```

## 预期效果

### 修复前(当前问题)
```
第1次预览:
  - 下载到 31% -> 关闭 -> ⚠️ 无 resumeData

第2次预览:
  - 发现任务信息: 进度 31%
  - 但没有 resumeData,创建全新下载
  - 进度从 0% 开始 ❌
```

### 修复后
```
第1次预览:
  - 下载到 31% (7MB) -> 关闭
  - 临时文件: 7MB ✅

第2次预览:
  - 检查临时文件: 7MB ✅
  - 发送 Range: bytes=7340032-
  - 继续下载到 60% (13MB) ✅
  - 进度显示: 31% -> 32% -> ... -> 60% ✅

第3次预览:
  - 检查临时文件: 13MB ✅
  - 发送 Range: bytes=13631283-
  - 继续下载到 100% ✅
```

## 实现清单

- [ ] 修改 `ResumableDownloadTask` 类
  - [ ] 将 `downloadTask: URLSessionDownloadTask?` 改为 `dataTask: URLSessionDataTask?`
  - [ ] 添加 `tempFileURL: URL` 属性
  
- [ ] 修改 `ResumableDownloadManager`
  - [ ] 实现 `tempFileURL(for:)` 方法
  - [ ] 修改 `startDownload()` 使用 DataTask + Range header
  - [ ] 修改 `pauseDownload()` 不依赖 resumeData
  - [ ] 修改 `resumeDownload()` 使用 Range header
  
- [ ] 实现 `URLSessionDataDelegate`
  - [ ] `urlSession(_:dataTask:didReceive:)`  接收响应头,获取总大小
  - [ ] `urlSession(_:dataTask:didReceive:)` 接收数据并追加写入文件
  - [ ] `urlSession(_:task:didCompleteWithError:)` 处理完成/错误

- [ ] 清理功能
  - [ ] 删除所有 `resumeData` 相关代码
  - [ ] 添加临时文件清理逻辑

- [ ] 测试验证
  - [ ] 快速打开/关闭预览,验证进度保存
  - [ ] 多次恢复下载,验证进度累加
  - [ ] App 重启后恢复,验证持久化

## 总结

手动 Range 请求的断点续传方案彻底解决了 iOS `resumeData` 机制的不可靠性问题,提供了:

1. **完全可控的下载管理**
2. **精确的进度追踪**
3. **可靠的跨会话恢复**
4. **更好的用户体验**

这是生产环境中大文件下载的标准做法。



