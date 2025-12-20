# 断点续传 - App 重启恢复机制说明

## 问题回答

### 问题 1: 暂停加载后，明天再来加载会出现什么情况？

**答案：取决于 resumeData 是否仍然有效。**

#### 情况 A: resumeData 仍有效（通常在 24 小时内）

1. 打开视频详情页
2. 系统检测到有未完成的下载（通过 `hasUnfinishedDownload` 检查）
3. 自动尝试恢复下载任务
4. 下载按钮显示为"恢复"状态（绿色播放图标）
5. 点击恢复按钮，从上次的断点继续下载

**用户体验：**
```
🔍 发现未完成的下载: video.mp4 (进度: 45%)
✅ 恢复下载任务成功

[显示恢复按钮 ▶️]
点击后 → 从 45% 继续下载
```

#### 情况 B: resumeData 已失效（超过 24 小时或临时文件被清理）

1. 打开视频详情页
2. 系统检测到有任务信息，但 resumeData 已失效
3. 自动清理失效的任务信息
4. 下载按钮显示为"开始下载"状态（普通下载图标）
5. 需要重新开始下载

**用户体验：**
```
🔍 发现未完成的下载: video.mp4 (进度: 45%)
⚠️ resumeData 已失效，需要重新下载
🧹 清理过期任务: video.mp4

[显示下载按钮 ⬇️]
点击后 → 从 0% 重新开始下载
```

**为什么会失效？**
- URLSession 的 resumeData 包含临时文件路径
- 临时文件可能被系统清理（磁盘空间不足、系统清理机制）
- 服务器端文件发生变更（文件被修改、删除）
- resumeData 创建时间超过有效期（通常 24 小时）

### 问题 2: 暂停后退出 App，重新进入能否断点续传？

**答案：可以，但有条件。**

#### 实现机制

##### 1. 暂停时保存信息

当用户暂停下载时，系统会保存两个文件：

**resumeData（二进制数据）**
- 路径：`~/Library/Caches/DownloadResumeData/{taskId}.resumedata`
- 内容：URLSession 内部数据，包含已下载的字节数、临时文件路径等

**任务信息（JSON 格式）**
- 路径：`~/Library/Caches/DownloadTaskInfo/{taskId}.json`
- 内容：
```json
{
  "taskId": "abc-123-def",
  "rootId": "root1",
  "fileId": "file456",
  "fileName": "video.mp4",
  "urlString": "http://192.168.1.100:8080/image/download?rootId=root1&fileId=file456",
  "createdAt": "2025-12-18T10:30:00Z",
  "downloadedBytes": 25600000,
  "totalBytes": 56789000,
  "progress": 0.45
}
```

##### 2. App 重启时的检测流程

```
App 启动
  ↓
ResumableDownloadManager 初始化
  ↓
扫描 DownloadTaskInfo 目录
  ↓
清理超过 24 小时的任务
  ↓
保留有效任务（等待用户恢复）
  ↓
用户打开视频详情页
  ↓
检测该文件是否有未完成的任务
  ↓
如果有 → 显示恢复按钮
  ↓
用户点击恢复 → 从断点继续下载
```

##### 3. 关键代码

**检测未完成的下载：**
```swift
func hasUnfinishedDownload(rootId: String, fileId: String) -> DownloadTaskInfo? {
    // 1. 检查活动任务
    if let activeTask = activeTasks.values.first(where: { 
        $0.rootId == rootId && $0.fileId == fileId 
    }) {
        return activeTask.toInfo()
    }
    
    // 2. 检查磁盘上的任务信息
    // 扫描 DownloadTaskInfo 目录
    // 匹配 rootId 和 fileId
    
    return nil
}
```

**恢复下载任务：**
```swift
func restoreDownload(rootId: String, fileId: String, baseURL: String) -> ResumableDownloadTask? {
    guard let info = hasUnfinishedDownload(rootId: rootId, fileId: fileId) else {
        return nil
    }
    
    // 尝试加载 resumeData
    guard let resumeData = loadResumeData(taskId: info.taskId) else {
        // resumeData 不存在或已失效
        deleteTaskInfo(taskId: info.taskId)
        return nil
    }
    
    // 创建任务并恢复进度信息
    let task = ResumableDownloadTask(...)
    task.resumeData = resumeData
    task.downloadedBytes = info.downloadedBytes
    task.totalBytes = info.totalBytes
    task.progress = info.progress
    task.state = .paused
    
    return task
}
```

**UI 检测：**
```swift
.task {
    // 🔥 检查是否有未完成的下载
    checkUnfinishedDownload()
    
    // 正常加载视频
    if file.type == .video {
        await loadVideo()
    }
}

private func checkUnfinishedDownload() {
    if let taskInfo = downloadManager.hasUnfinishedDownload(rootId: root.id, fileId: file.id) {
        // 尝试恢复下载
        if let restoredTask = downloadManager.restoreDownload(...) {
            self.downloadTask = restoredTask
            // 显示恢复按钮
        }
    }
}
```

#### 测试场景

##### 场景 A: 短时间内（几分钟到几小时）

1. 开始下载视频，下载到 50%
2. 点击暂停
3. 完全关闭 App（杀掉进程）
4. 5 分钟后重新打开 App
5. 进入同一视频的详情页

**预期结果：**
- ✅ 检测到未完成的下载
- ✅ 显示"已暂停"状态和恢复按钮
- ✅ 点击恢复，从 50% 继续下载
- ✅ 成功下载完成

##### 场景 B: 第二天（24 小时内）

1. 开始下载视频，下载到 30%
2. 点击暂停
3. 完全关闭 App
4. 第二天（20 小时后）重新打开 App
5. 进入同一视频的详情页

**预期结果（resumeData 仍有效）：**
- ✅ 检测到未完成的下载
- ✅ resumeData 仍有效
- ✅ 显示"已暂停"状态和恢复按钮
- ✅ 点击恢复，从 30% 继续下载

**可能结果（resumeData 已失效）：**
- ⚠️ 检测到未完成的下载
- ⚠️ resumeData 已失效（临时文件被清理）
- ⚠️ 自动清理任务信息
- ⚠️ 显示普通下载按钮
- ❌ 需要从 0% 重新下载

##### 场景 C: 超过 24 小时

1. 开始下载视频，下载到 40%
2. 点击暂停
3. 完全关闭 App
4. 第三天（50 小时后）重新打开 App

**预期结果：**
- 🧹 App 启动时自动清理过期任务（超过 24 小时）
- 🧹 删除 resumeData 和任务信息
- ✅ 进入视频详情页时，显示普通下载按钮
- ❌ 无法断点续传，需要重新下载

## 技术细节

### 1. 任务信息持久化

```swift
struct DownloadTaskInfo: Codable {
    let taskId: String
    let rootId: String
    let fileId: String
    let fileName: String
    let urlString: String
    let createdAt: Date          // 🔥 创建时间，用于判断是否过期
    let downloadedBytes: Int64   // 🔥 已下载字节，用于显示进度
    let totalBytes: Int64        // 🔥 总字节数
    let progress: Double         // 🔥 进度百分比
}
```

### 2. 自动清理过期任务

```swift
private func cleanupExpiredTasks() {
    let expirationInterval: TimeInterval = 24 * 3600 // 24小时
    
    for taskInfo in allTaskInfos {
        let age = Date().timeIntervalSince(taskInfo.createdAt)
        
        if age > expirationInterval {
            // 清理过期任务
            deleteTaskInfo(taskId: taskInfo.taskId)
            deleteResumeData(taskId: taskInfo.taskId)
        }
    }
}
```

**清理时机：**
- App 启动时自动清理
- 可以手动调用清理方法

### 3. resumeData 有效性检测

```swift
func restoreDownload(...) -> ResumableDownloadTask? {
    guard let resumeData = loadResumeData(taskId: info.taskId) else {
        // resumeData 不存在或无法读取
        print("⚠️ resumeData 不存在或已失效")
        deleteTaskInfo(taskId: info.taskId)
        return nil
    }
    
    // 尝试使用 resumeData 创建下载任务
    let downloadTask = session.downloadTask(withResumeData: resumeData)
    
    // 如果创建失败，URLSession 会在 didCompleteWithError 回调中通知
    // 此时可以判断 resumeData 是否真正有效
}
```

### 4. 状态同步

**暂停时：**
```swift
func pauseDownload(task: ResumableDownloadTask) {
    downloadTask.cancel { resumeDataOrNil in
        if let resumeData = resumeDataOrNil {
            // 保存 resumeData
            self.saveResumeData(resumeData, taskId: task.id)
            
            // 🔥 保存任务信息
            self.saveTaskInfo(task)
            
            task.state = .paused
        }
    }
}
```

**网络中断时：**
```swift
func urlSession(_ session: URLSession, task: URLSessionTask, 
               didCompleteWithError error: Error?) {
    if let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
        // 保存 resumeData
        saveResumeData(resumeData, taskId: taskId)
        
        // 🔥 保存任务信息（网络中断时自动保存）
        saveTaskInfo(downloadTask)
        
        downloadTask.state = .paused
    }
}
```

## 存储结构

### 文件系统布局

```
~/Library/Caches/
├── DownloadResumeData/          # resumeData 存储
│   ├── abc-123-def.resumedata   # 任务1的断点数据
│   ├── xyz-456-uvw.resumedata   # 任务2的断点数据
│   └── ...
│
├── DownloadTaskInfo/            # 任务信息存储（新增）
│   ├── abc-123-def.json         # 任务1的元信息
│   ├── xyz-456-uvw.json         # 任务2的元信息
│   └── ...
│
└── ServerMedia/                 # 完整文件缓存
    ├── thumbnails/
    └── fullImages/
```

### 单个任务的文件

```
abc-123-def.resumedata          # URLSession 的断点数据（二进制）
abc-123-def.json                # 任务元信息（JSON）
```

**JSON 示例：**
```json
{
  "taskId": "abc-123-def",
  "rootId": "root1",
  "fileId": "file456",
  "fileName": "vacation_video.mp4",
  "urlString": "http://192.168.1.100:8080/image/download?rootId=root1&fileId=file456",
  "createdAt": "2025-12-18T10:30:00Z",
  "downloadedBytes": 25600000,
  "totalBytes": 56789000,
  "progress": 0.4506
}
```

## 优点

### 1. 数据持久化
- ✅ 任务信息保存到磁盘，App 重启不丢失
- ✅ 支持多个文件的下载进度跟踪

### 2. 自动清理
- ✅ 过期任务自动清理，不占用磁盘空间
- ✅ 避免无效的 resumeData 堆积

### 3. 用户体验
- ✅ 用户无需重新操作，系统自动识别未完成的下载
- ✅ 明确的状态提示（有效/失效）

### 4. 容错机制
- ✅ resumeData 失效时自动降级为重新下载
- ✅ 网络中断时自动保存进度

## 注意事项

### 1. resumeData 有效性不保证

**原因：**
- 临时文件路径：resumeData 包含临时文件路径，文件被清理后失效
- 系统清理：iOS 会定期清理临时文件
- 服务器变更：服务器端文件变更会导致 resumeData 失效

**解决方案：**
- 24 小时清理机制
- 尝试恢复失败时自动降级

### 2. 磁盘空间

**考虑：**
- resumeData 文件通常很小（几 KB）
- 任务信息 JSON 也很小（< 1 KB）
- 但临时文件可能很大（视频文件的已下载部分）

**建议：**
- 定期清理过期任务
- 监控磁盘空间
- 提供手动清理选项

### 3. 并发任务

**当前实现：**
- 支持多个文件同时有未完成的下载
- 每个文件的下载状态独立管理

**建议：**
- 限制同时活动的下载任务数
- 提供下载队列管理

### 4. 后台下载（未实现）

**当前限制：**
- 使用 `URLSessionConfiguration.default`
- 不支持 App 退到后台继续下载

**如需支持：**
```swift
let config = URLSessionConfiguration.background(withIdentifier: "com.app.download")
session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
```

## 使用建议

### 对于用户

1. **尽量在 24 小时内完成下载**
   - 暂停后尽快恢复，避免 resumeData 失效

2. **注意磁盘空间**
   - 大文件下载时确保有足够空间

3. **网络稳定时下载**
   - 虽然支持断点续传，但频繁中断仍会影响体验

4. **重新下载**
   - 如果 resumeData 失效，重新下载是唯一选择

### 对于开发者

1. **提供清理选项**
   - 在设置中提供"清理未完成的下载"功能

2. **显示提示信息**
   - 告知用户 resumeData 有效期
   - 提示用户 resumeData 失效的原因

3. **优化用户体验**
   - 自动重试失败的下载
   - WiFi 优先策略

4. **监控和日志**
   - 记录 resumeData 失效的频率
   - 优化清理策略

## 总结

| 场景 | resumeData 状态 | 能否断点续传 | 用户体验 |
|------|---------------|------------|---------|
| 暂停后立即恢复 | ✅ 有效 | ✅ 可以 | 从断点继续 |
| 几小时后恢复 | ✅ 有效（通常） | ✅ 可以 | 从断点继续 |
| 24小时内恢复 | ⚠️ 可能有效 | ⚠️ 可能 | 尝试恢复，失败则重新下载 |
| 超过24小时 | ❌ 已清理 | ❌ 不可以 | 重新下载 |
| 临时文件被清理 | ❌ 失效 | ❌ 不可以 | 重新下载 |
| 服务器文件变更 | ❌ 失效 | ❌ 不可以 | 重新下载 |

**关键点：**
1. ✅ **短时间内（几小时）断点续传几乎100%成功**
2. ⚠️ **24小时内有一定概率成功（取决于系统是否清理临时文件）**
3. ❌ **超过24小时自动清理，需要重新下载**
4. ✅ **App重启后能够识别未完成的下载，并尝试恢复**

## 完成时间

2025年12月18日

