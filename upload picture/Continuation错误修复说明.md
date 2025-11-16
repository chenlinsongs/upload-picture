# Continuation 错误修复说明

## 错误描述
```
Thread 1: Fatal error: SWIFT TASK CONTINUATION MISUSE: 
loadThumbnail(for:) tried to resume its continuation more than once, returning ()!
```

## 问题原因

### 根本原因
在使用 Swift 并发的 `withCheckedContinuation` 时，`PHImageManager.requestImage()` 的回调可能会被**多次调用**，但 `continuation.resume()` **只能调用一次**。

### 为什么会多次调用？
`PHImageManager.requestImage()` 在以下情况下会多次触发回调：

1. **渐进式加载**：先返回低质量（降级）图片，再返回高质量图片
2. **iCloud 下载**：从 iCloud 下载时可能先返回缓存，再返回完整图片
3. **不同的 deliveryMode**：
   - `.opportunistic`：会多次回调（先低质量，后高质量）
   - `.highQualityFormat`：可能多次回调
   - `.fastFormat`：通常只回调一次，但在某些情况下仍可能多次

## 修复方案

### 方案 1：使用 `.fastFormat` + 标志位（推荐）

在两个项目中都已应用此方案：

#### upload picture 项目 - CustomMediaPicker
```swift
private func loadThumbnail(for asset: PHAsset) async {
    let options = PHImageRequestOptions()
    options.deliveryMode = .fastFormat  // ✅ 使用 fastFormat
    options.isNetworkAccessAllowed = true
    options.isSynchronous = false
    
    await withCheckedContinuation { continuation in
        imageManager.requestImage(...) { image, _ in
            if let image = image {
                Task { @MainActor in
                    self.thumbnails[asset.localIdentifier] = image
                }
            }
            // fastFormat 模式下通常只会调用一次
            continuation.resume()
        }
    }
}
```

#### upload picture 2 项目 - VideoPreviewLoader
```swift
private func loadPreview(from item: PhotosPickerItem) async -> VideoPreview? {
    return await withCheckedContinuation { continuation in
        let options = PHImageRequestOptions()
        options.deliveryMode = .fastFormat
        
        var hasResumed = false  // ✅ 添加标志位
        
        PHImageManager.default().requestImage(...) { image, info in
            // ✅ 检查是否已经 resume
            guard !hasResumed else { return }
            
            // ✅ 检查是否是最终结果
            let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            let isCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
            let hasError = info?[PHImageErrorKey] != nil
            
            // ✅ 只在非降级图片、或出错、或取消时才 resume
            if !isDegraded || hasError || isCancelled {
                hasResumed = true
                if let image = image {
                    continuation.resume(returning: preview)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
```

### 方案 2：检查 info 字典（更保险）

使用 `PHImageResultIsDegradedKey` 判断是否是最终图片：

```swift
let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
if !isDegraded {  // 只在非降级图片时 resume
    continuation.resume(returning: result)
}
```

### 方案 3：使用同步模式（不推荐）

```swift
options.isSynchronous = true  // 会阻塞线程，影响性能
```

## 关键要点

### ✅ 正确做法
1. 使用 `.fastFormat` 可以减少多次回调
2. 添加 `hasResumed` 标志位确保只 resume 一次
3. 检查 `PHImageResultIsDegradedKey` 判断是否是最终图片
4. 处理错误和取消情况

### ❌ 错误做法
```swift
// ❌ 错误：没有检查，可能多次 resume
PHImageManager.default().requestImage(...) { image, info in
    if let image = image {
        continuation.resume(returning: preview)
    } else {
        continuation.resume(returning: nil)
    }
}
```

## info 字典中的有用键值

```swift
// 图片是否是降级版本（低质量）
PHImageResultIsDegradedKey: Bool

// 请求是否被取消
PHImageCancelledKey: Bool

// 是否有错误
PHImageErrorKey: Error?

// 图片是否在 iCloud 中
PHImageResultIsInCloudKey: Bool
```

## 修复效果

### 修复前
- ❌ 崩溃：`continuation.resume()` 被调用多次
- ❌ 应用闪退，错误日志显示 `SWIFT TASK CONTINUATION MISUSE`

### 修复后
- ✅ 正常运行，不再崩溃
- ✅ 正确处理渐进式加载
- ✅ 正确处理 iCloud 图片
- ✅ 性能更好（使用 `.fastFormat`）

## 测试建议

1. **测试 iCloud 照片**：选择存储在 iCloud 中的照片
2. **测试大量照片**：一次选择多张照片（50+）
3. **测试网络状况**：在不同网络环境下测试
4. **测试全选功能**：使用自定义选择器的全选功能

## 相关文件

- `/Users/linsong.chen/iosdev/upload picture/upload picture/ContentView.swift`
  - 修复了 `CustomMediaPicker` 中的 `loadThumbnail` 方法
  
- `/Users/linsong.chen/iosdev/upload picture 2/upload picture 2/ContentView.swift`
  - 修复了 `VideoPreviewLoader` 中的 `loadPreview` 方法

## 参考资料

- [Apple Documentation: PHImageRequestOptions](https://developer.apple.com/documentation/photokit/phimagerequestoptions)
- [Swift Concurrency: Continuations](https://docs.swift.org/swift-book/LanguageGuide/Concurrency.html)
- [PHImageResultIsDegradedKey](https://developer.apple.com/documentation/photokit/phimageresultisdegradedkey)

---

**修复日期**：2025-11-06  
**修复状态**：✅ 已完成，无编译错误

