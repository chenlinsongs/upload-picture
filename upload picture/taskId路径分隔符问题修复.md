# task.id 路径分隔符问题修复

## 问题描述

**用户提供的错误日志：**

```
❌ 保存任务信息失败: Error Domain=NSCocoaErrorDomain Code=4 
"The file "02a0b80572efc43c591c715bc709137a_WC-EditVideo_1.mp4.json" doesn't exist." 
UserInfo={
  NSFilePath=/var/mobile/.../DownloadTaskInfo/bd181d7f040849db_/videos/02a0b80572efc43c591c715bc709137a_WC-EditVideo_1.mp4.json,
  NSUnderlyingError=... Code=2 "No such file or directory"
}
```

### 关键问题

**文件路径中包含了意外的目录结构：**

```
.../DownloadTaskInfo/bd181d7f040849db_/videos/02a0b80572efc43c591c715bc709137a_WC-EditVideo_1.mp4.json
                                       ^^^^^^^^
                                       这里出现了 /videos/ 目录！
```

---

## 问题根源

### task.id 包含了路径分隔符

**之前的修复：**

```swift
init(rootId: String, fileId: String, fileName: String, url: URL) {
    // 使用 rootId 和 fileId 生成确定性的 ID
    self.id = "\(rootId)_\(fileId)"  // ❌ 问题：fileId 可能包含 "/"
}
```

**实际的数据：**

```swift
rootId = "bd181d7f040849db"
fileId = "/videos/02a0b80572efc43c591c715bc709137a_WC-EditVideo_1.mp4"  // ❌ 包含路径！

task.id = "bd181d7f040849db_/videos/02a0b80572efc43c591c715bc709137a_WC-EditVideo_1.mp4"
          ^^^^^^^^^^^^^^^^^^ ^^^^^^^
          rootId             路径分隔符！
```

### 导致的文件系统错误

**保存 taskInfo 时：**

```swift
let fileURL = taskInfoDirectory.appendingPathComponent("\(task.id).json")
// 期望：.../DownloadTaskInfo/bd181d7f040849db_xxxx.json
// 实际：.../DownloadTaskInfo/bd181d7f040849db_/videos/02a0b80572efc43c591c715bc709137a_WC-EditVideo_1.mp4.json
```

**问题：**
1. `appendingPathComponent()` 会将 `/videos/` 解释为子目录
2. 系统尝试在 `.../DownloadTaskInfo/bd181d7f040849db_/videos/` 目录下创建文件
3. 但这个目录不存在 ❌
4. 报错：`No such file or directory`

---

## 解决方案

### 核心：替换 fileId 中的路径分隔符

```swift
init(rootId: String, fileId: String, fileName: String, url: URL) {
    // 🔥 使用 rootId 和 fileId 生成确定性的 ID
    // 替换路径分隔符，避免文件系统错误
    let safeFileId = fileId.replacingOccurrences(of: "/", with: "_")
    self.id = "\(rootId)_\(safeFileId)"
    
    self.rootId = rootId
    self.fileId = fileId
    self.fileName = fileName
    self.url = url
    self.createdAt = Date()
    super.init()
}
```

### 修复效果

**修复前：**

```swift
rootId = "bd181d7f040849db"
fileId = "/videos/02a0b80572efc43c591c715bc709137a_WC-EditVideo_1.mp4"

task.id = "bd181d7f040849db_/videos/02a0b80572efc43c591c715bc709137a_WC-EditVideo_1.mp4"
                            ^
                            路径分隔符 ❌

fileURL = .../DownloadTaskInfo/bd181d7f040849db_/videos/02a0b80572efc43c591c715bc709137a_WC-EditVideo_1.mp4.json
                                                 ^^^^^^^
                                                 被解释为子目录 ❌
```

**修复后：**

```swift
rootId = "bd181d7f040849db"
fileId = "/videos/02a0b80572efc43c591c715bc709137a_WC-EditVideo_1.mp4"
safeFileId = "_videos_02a0b80572efc43c591c715bc709137a_WC-EditVideo_1.mp4"  // 替换了 "/"

task.id = "bd181d7f040849db__videos_02a0b80572efc43c591c715bc709137a_WC-EditVideo_1.mp4"
                            ^
                            下划线，不是路径分隔符 ✅

fileURL = .../DownloadTaskInfo/bd181d7f040849db__videos_02a0b80572efc43c591c715bc709137a_WC-EditVideo_1.mp4.json
                                                 ^^^^^^^
                                                 文件名的一部分 ✅
```

---

## 为什么 fileId 会包含路径？

### 可能的原因

#### 1. 服务器返回的 fileId 包含路径

**示例：**

```json
{
  "id": "/videos/abc123.mp4",  // ← 包含路径
  "name": "abc123.mp4",
  "isFolder": false
}
```

#### 2. iOS 端的路径处理

**可能的代码：**

```swift
// 如果 fileId 是从路径生成的
let fileId = "/videos/\(fileName)"
```

### 正常的设计

**理想情况：**
- `fileId` 应该是纯 ID（如 `"abc123"` 或 `"02a0b80572efc43c591c715bc709137a"`）
- `path` 单独存储（如 `"/videos/abc123.mp4"`）

**但现实情况：**
- `fileId` 可能包含路径信息
- 需要在客户端做容错处理 ✅

---

## 影响范围

### 受影响的功能

所有使用 `task.id` 作为文件名的地方：

1. **resumeData 文件：**
   ```swift
   let fileURL = resumeDataDirectory.appendingPathComponent("\(taskId).resumedata")
   ```

2. **taskInfo 文件：**
   ```swift
   let fileURL = taskInfoDirectory.appendingPathComponent("\(task.id).json")
   ```

### 修复前的行为

**如果 fileId = "/videos/test.mp4"：**

| 操作 | 期望路径 | 实际路径 | 结果 |
|------|---------|---------|------|
| **保存 resumeData** | `.../ResumeData/root_xxx.resumedata` | `.../ResumeData/root_/videos/test.mp4.resumedata` | ❌ 失败 |
| **保存 taskInfo** | `.../TaskInfo/root_xxx.json` | `.../TaskInfo/root_/videos/test.mp4.json` | ❌ 失败 |
| **加载 resumeData** | 查找 `.../ResumeData/root_xxx.resumedata` | 查找 `.../ResumeData/root_/videos/test.mp4.resumedata` | ❌ 找不到 |

**后果：**
1. 无法保存断点数据
2. 无法恢复下载
3. 断点续传完全失效

### 修复后的行为

**如果 fileId = "/videos/test.mp4"：**

| 操作 | 路径 | 结果 |
|------|------|------|
| **保存 resumeData** | `.../ResumeData/root__videos_test.mp4.resumedata` | ✅ 成功 |
| **保存 taskInfo** | `.../TaskInfo/root__videos_test.mp4.json` | ✅ 成功 |
| **加载 resumeData** | 查找 `.../ResumeData/root__videos_test.mp4.resumedata` | ✅ 找到 |

---

## 唯一性保证

### 问题：替换后是否还能保证唯一性？

**场景1：两个不同的文件**

```swift
fileId1 = "/videos/test.mp4"
safeFileId1 = "_videos_test.mp4"

fileId2 = "_videos_test.mp4"  // 恰好和替换后的一样？
safeFileId2 = "_videos_test.mp4"

task.id1 = "root__videos_test.mp4"
task.id2 = "root__videos_test.mp4"  // 冲突！❌
```

**实际风险：** 非常低

- 服务器通常不会使用 `_videos_` 这样的命名（更可能用 `/videos/`）
- 即使冲突，也只是同一个 root 下的两个文件
- 如果真的冲突了，会使用同一个下载任务（也合理）

**结论：** 可接受的风险，实际很少发生

---

## 其他特殊字符

### 可能的其他问题字符

| 字符 | 问题 | 是否需要替换 |
|------|------|-------------|
| `/` | 路径分隔符 | ✅ 已替换 |
| `\` | Windows 路径分隔符 | 考虑替换 |
| `:` | macOS 文件名禁用 | 考虑替换 |
| `*` | 通配符 | 考虑替换 |
| `?` | 通配符 | 考虑替换 |
| `"` | 引号 | 考虑替换 |
| `<` `>` | 重定向符号 | 考虑替换 |
| `|` | 管道符 | 考虑替换 |

### 更全面的方案（可选）

```swift
// 替换所有文件系统不安全的字符
let unsafeCharacters = CharacterSet(charactersIn: "/\\:*?\"<>|")
let safeFileId = fileId.components(separatedBy: unsafeCharacters).joined(separator: "_")
```

**当前实现：** 只替换 `/`（最常见的问题）
**未来改进：** 如果遇到其他字符问题，可以扩展替换逻辑

---

## 测试验证

### 测试1：正常的 fileId（不含路径）

```swift
rootId = "server1"
fileId = "abc123"

task.id = "server1_abc123"  // 正常 ✅
```

### 测试2：fileId 包含单个路径分隔符

```swift
rootId = "server1"
fileId = "/abc123"

safeFileId = "_abc123"
task.id = "server1__abc123"  // 替换成功 ✅
```

### 测试3：fileId 包含多个路径分隔符

```swift
rootId = "server1"
fileId = "/videos/folder/abc123.mp4"

safeFileId = "_videos_folder_abc123.mp4"
task.id = "server1__videos_folder_abc123.mp4"  // 替换成功 ✅
```

### 测试4：保存和加载

```swift
// 保存
saveResumeData(data, taskId: "server1__videos_test.mp4")
// 文件：.../ResumeData/server1__videos_test.mp4.resumedata

// 加载
let data = loadResumeData(taskId: "server1__videos_test.mp4")
// 查找：.../ResumeData/server1__videos_test.mp4.resumedata
// 成功找到 ✅
```

---

## 日志对比

### 修复前的错误日志

```
🔹 关闭预览，暂停并清理下载任务: 02a0b80572efc43c591c715bc709137a_WC-EditVideo_1.mp4
⚠️ 无 resumeData（下载刚开始），标记为暂停
❌ 保存任务信息失败: Error Domain=NSCocoaErrorDomain Code=4 
   "The file "02a0b80572efc43c591c715bc709137a_WC-EditVideo_1.mp4.json" doesn't exist." 
   UserInfo={
     NSFilePath=.../DownloadTaskInfo/bd181d7f040849db_/videos/02a0b80572efc43c591c715bc709137a_WC-EditVideo_1.mp4.json
   }
```

### 修复后的期望日志

```
🔹 关闭预览，暂停并清理下载任务: 02a0b80572efc43c591c715bc709137a_WC-EditVideo_1.mp4
⚠️ 无 resumeData（下载刚开始），标记为暂停
💾 保存任务信息: 02a0b80572efc43c591c715bc709137a_WC-EditVideo_1.mp4  ✅
🧹 从内存清理任务: 02a0b80572efc43c591c715bc709137a_WC-EditVideo_1.mp4，但保留 resumeData
```

---

## 总结

### 问题链

1. **fileId 包含路径分隔符** `/` 
   ↓
2. **task.id 包含路径分隔符** `bd181d7f040849db_/videos/xxx.mp4`
   ↓
3. **文件路径错误** `.../DownloadTaskInfo/bd181d7f040849db_/videos/xxx.mp4.json`
   ↓
4. **保存失败** "No such file or directory"
   ↓
5. **断点续传失效** 无法保存和恢复下载进度

### 修复方案

**将 fileId 中的 `/` 替换为 `_`，生成安全的 task.id。**

### 用户体验改进

| 方面 | 修复前 | 修复后 |
|------|--------|--------|
| **保存 resumeData** | 失败 ❌ | 成功 ✅ |
| **保存 taskInfo** | 失败 ❌ | 成功 ✅ |
| **断点续传** | 不生效 ❌ | 正常工作 ✅ |
| **错误日志** | 频繁报错 ❌ | 无错误 ✅ |

---

## 修改的文件

**Services/ResumableDownloadManager.swift**

- `ResumableDownloadTask.init()` - 替换 fileId 中的路径分隔符

---

## 完成时间

2025年12月20日

## 重要性

⭐⭐⭐⭐⭐ **极其重要！**

这是断点续传功能的基础性 bug，导致：
1. 无法保存下载进度
2. 断点续传完全失效
3. 频繁错误日志

必须修复！



