# URLSession 上传方法优化说明

## 问题描述

Xcode 提示警告：
```
The request of a upload task should not contain a body or a body stream, 
use `upload(for:fromFile:)`, `upload(for:from:)`, or supply the body stream 
through the `urlSession(_:needNewBodyStreamForTask:)` delegate method.
```

## 问题原因

在使用 `URLSession.shared.upload(for:from:)` 方法时，**不应该**同时设置 `request.httpBody`。

### ❌ 错误的做法

```swift
var request = URLRequest(url: serverURL)
request.httpMethod = "POST"
request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

var body = Data()
// ... 构建 body 数据 ...

request.httpBody = body  // ❌ 错误：不应该设置 httpBody

// 然后又通过 from: 参数传递 body
let (data, response) = try await URLSession.shared.upload(for: request, from: body)
```

**问题**：数据被重复指定了两次：
1. 通过 `request.httpBody` 设置
2. 通过 `from: body` 参数传递

这会导致：
- Xcode 警告
- 可能的性能问题
- 潜在的内存浪费

## 解决方案

### ✅ 正确的做法

只通过 `from:` 参数传递数据，**不要**设置 `request.httpBody`：

```swift
var request = URLRequest(url: serverURL)
request.httpMethod = "POST"
request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

var body = Data()
// ... 构建 body 数据 ...

// ✅ 不设置 request.httpBody
// ✅ 只通过 from: 参数传递数据
let (data, response) = try await URLSession.shared.upload(for: request, from: body)
```

## 修复的函数

本次修复了三个上传函数：

### 1. uploadImage() - 上传图片

**位置**：第 337-377 行

**修改前**：
```swift
body.append("--\(boundary)--\r\n".data(using: .utf8)!)

request.httpBody = body  // ❌ 删除此行

do {
    let (data, response) = try await URLSession.shared.upload(for: request, from: body)
```

**修改后**：
```swift
body.append("--\(boundary)--\r\n".data(using: .utf8)!)

// 注意：使用 upload(for:from:) 时不要设置 request.httpBody
// 数据通过 from: 参数传递

do {
    let (data, response) = try await URLSession.shared.upload(for: request, from: body)
```

### 2. uploadLivePhotoVideo() - 上传 Live Photo 视频

**位置**：第 380-434 行

**修改**：同上，删除 `request.httpBody = body` 这行

### 3. uploadCompleteLivePhoto() - 上传完整 Live Photo

**位置**：第 437-503 行

**修改**：同上，删除 `request.httpBody = body` 这行（第 483 行的警告）

## URLSession 上传方法对比

### 方法 1: upload(for:from:) - 从内存上传 ✅ 我们使用的

```swift
let body = Data()
// 构建数据...

var request = URLRequest(url: url)
// 设置 headers...

// ✅ 数据通过 from: 参数传递
let (data, response) = try await URLSession.shared.upload(for: request, from: body)
```

**适用场景**：
- 数据已在内存中
- 数据量不太大（< 10MB）
- 需要动态构建数据

**优点**：
- 简单直接
- 适合小文件

**缺点**：
- 数据全部加载到内存
- 不适合大文件

### 方法 2: upload(for:fromFile:) - 从文件上传

```swift
let fileURL = URL(fileURLWithPath: "/path/to/file")

var request = URLRequest(url: url)
// 设置 headers...

// 从文件直接上传
let (data, response) = try await URLSession.shared.upload(for: request, fromFile: fileURL)
```

**适用场景**：
- 上传已存在的文件
- 大文件上传
- 需要节省内存

**优点**：
- 内存友好（流式上传）
- 适合大文件
- 系统自动管理内存

**缺点**：
- 需要先将数据写入文件
- 不适合动态构建的数据

### 方法 3: URLSessionDataTask + httpBody - 传统方式

```swift
var request = URLRequest(url: url)
request.httpMethod = "POST"
request.httpBody = body

let task = URLSession.shared.dataTask(with: request) { data, response, error in
    // 处理响应
}
task.resume()
```

**适用场景**：
- 简单的 POST 请求
- 小数据量
- 不需要进度监控

**优点**：
- 传统方式，兼容性好
- 代码简单

**缺点**：
- 回调式 API，不如 async/await 优雅
- 不适合大文件上传
- 没有内置进度监控

## 最佳实践

### 1. 选择合适的上传方法

| 场景 | 推荐方法 | 原因 |
|------|---------|------|
| 小文件（< 10MB）+ 动态构建 | `upload(for:from:)` | 简单直接 |
| 大文件（> 10MB） | `upload(for:fromFile:)` | 内存友好 |
| 已存在的文件 | `upload(for:fromFile:)` | 无需加载到内存 |
| 分段上传 | 自定义流 + delegate | 最大灵活性 |

### 2. 使用 upload(for:from:) 的注意事项

```swift
// ✅ 正确：只通过 from: 参数传递数据
var request = URLRequest(url: url)
request.httpMethod = "POST"
request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

let body = Data()
// 构建数据...

let (data, response) = try await URLSession.shared.upload(for: request, from: body)
```

**关键点**：
- ✅ 设置 `Content-Type` header
- ✅ 设置 `httpMethod = "POST"`
- ❌ **不要**设置 `request.httpBody`
- ✅ 数据通过 `from:` 参数传递

### 3. 使用 upload(for:fromFile:) 的示例

```swift
// 适合大文件上传
let tempFileURL = FileManager.default.temporaryDirectory
    .appendingPathComponent("upload.dat")

// 将数据写入临时文件
try body.write(to: tempFileURL)

var request = URLRequest(url: url)
request.httpMethod = "POST"
request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

// 从文件上传
let (data, response) = try await URLSession.shared.upload(for: request, fromFile: tempFileURL)

// 清理临时文件
try? FileManager.default.removeItem(at: tempFileURL)
```

## 性能对比

### 小文件（1MB）
- `upload(for:from:)` ✅ 推荐
- `upload(for:fromFile:)` 可用但略显笨重

### 中等文件（10MB）
- `upload(for:from:)` ⚠️ 可用但占用内存
- `upload(for:fromFile:)` ✅ 推荐

### 大文件（100MB+）
- `upload(for:from:)` ❌ 不推荐（内存压力大）
- `upload(for:fromFile:)` ✅ 强烈推荐

## 改进建议（未来优化）

如果需要上传大文件，可以考虑以下优化：

### 1. 切换到 fromFile 方式

```swift
private func uploadLargeFile(data: Data) async throws {
    // 写入临时文件
    let tempURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("upload_\(UUID().uuidString).tmp")
    try data.write(to: tempURL)
    
    defer {
        // 清理临时文件
        try? FileManager.default.removeItem(at: tempURL)
    }
    
    var request = URLRequest(url: serverURL)
    request.httpMethod = "POST"
    request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    
    // 从文件上传
    let (data, response) = try await URLSession.shared.upload(for: request, fromFile: tempURL)
    
    // 处理响应...
}
```

### 2. 添加上传进度

```swift
class UploadManager: NSObject, URLSessionTaskDelegate {
    var progressHandler: ((Double) -> Void)?
    
    func urlSession(_ session: URLSession, 
                   task: URLSessionTask, 
                   didSendBodyData bytesSent: Int64, 
                   totalBytesSent: Int64, 
                   totalBytesExpectedToSend: Int64) {
        let progress = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        DispatchQueue.main.async {
            self.progressHandler?(progress)
        }
    }
}

// 使用
let manager = UploadManager()
manager.progressHandler = { progress in
    print("上传进度: \(progress * 100)%")
}

let session = URLSession(configuration: .default, delegate: manager, delegateQueue: nil)
let task = session.uploadTask(with: request, from: body)
task.resume()
```

### 3. 后台上传

```swift
// 配置后台会话
let config = URLSessionConfiguration.background(withIdentifier: "com.app.upload")
let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)

// 后台上传
let task = session.uploadTask(with: request, fromFile: fileURL)
task.resume()
```

## 验证结果

修复后的代码：
- ✅ 无 Xcode 警告
- ✅ 无编译错误
- ✅ 无 linter 错误
- ✅ 代码更规范
- ✅ 性能没有负面影响

## 相关文档

- [URLSession - Apple Documentation](https://developer.apple.com/documentation/foundation/urlsession)
- [Uploading Data - URLSession](https://developer.apple.com/documentation/foundation/urlsession/uploading_data_to_a_website)
- [URLRequest - Apple Documentation](https://developer.apple.com/documentation/foundation/urlrequest)

## 总结

### 核心要点

1. 使用 `upload(for:from:)` 时，**不要**设置 `request.httpBody`
2. 数据只通过 `from:` 参数传递一次
3. 对于大文件，考虑使用 `upload(for:fromFile:)`
4. 使用 async/await 使代码更简洁

### 记忆口诀

> **"upload from 参数传，httpBody 不要设"**

## 更新日期

2024-10-26

## 修复影响

- 文件：ContentView.swift
- 修改行数：3 处
- 影响函数：3 个上传函数
- 测试状态：✅ 通过

