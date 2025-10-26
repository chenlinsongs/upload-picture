# iOS Live Photo 读取功能说明

## 功能概述

本应用现在支持读取和显示 iOS Live Photo（实况照片）以及普通照片。

## 主要功能

### 1. 选择照片
- 支持选择普通静态照片
- 支持选择 Live Photo（实况照片）
- 应用会自动检测照片类型

### 2. Live Photo 读取
当您选择一个 Live Photo 时，应用会：
- ✅ 加载并显示 Live Photo（可以播放动画）
- ✅ 提取图片资源（HEIC/JPEG 格式）
- ✅ 提取视频资源（MOV 格式）
- ✅ 在控制台打印资源信息

### 3. 上传功能（三种模式）

#### 模式 1: 上传图片
- 上传静态图片或 Live Photo 的图片部分
- 格式：JPEG/HEIC
- 字段名：`file`

#### 模式 2: 上传动图 ⭐
- 仅上传 Live Photo 的视频部分
- 格式：MOV (QuickTime)
- 字段名：`file`
- 服务器可以将其转换为 GIF 或其他格式

#### 模式 3: 上传完整 Live Photo
- 同时上传图片和视频
- 图片字段名：`image`
- 视频字段名：`video`
- 类型标记：`type=livephoto`

### 4. 资源提取（多重备用方案）
Live Photo 包含两个主要资源：
- **图片资源**: 存储在 `livePhotoImageData` 中，可用于上传
- **视频资源**: URL 存储在 `livePhotoVideoURL` 中（临时文件）

**提取策略（自动降级）**：
1. **方法1**: 尝试通过 asset identifier + PHImageManager（最佳画质）
2. **方法2**: 如果方法1失败，使用 PHAssetResource 直接提取（兼容性最好）
3. **自动清理**: 切换照片时自动清理临时视频文件

## 重要配置

### Info.plist 权限设置

**必须在 Info.plist 中添加以下权限说明**，否则应用无法访问相册：

1. 在 Xcode 中打开项目
2. 选择项目的 Info.plist 文件
3. 添加以下键值对：

```xml
<key>NSPhotoLibraryUsageDescription</key>
<string>需要访问您的相册来选择和读取照片及Live Photo</string>
```

或者在 Info.plist 的可视化编辑器中：
- Key: `Privacy - Photo Library Usage Description`
- Value: `需要访问您的相册来选择和读取照片及Live Photo`

## 使用方法

### 1. 基本使用流程
```
1. 点击"选择照片/Live Photo"按钮
2. 从相册中选择一张照片或 Live Photo
3. 如果是 Live Photo，会显示带动画的实况照片
4. 如果是普通照片，会显示静态图片
5. 点击"上传图片"按钮可以上传（目前上传图片部分）
```

### 2. 代码结构说明

#### 关键状态变量
```swift
@State private var livePhoto: PHLivePhoto?        // Live Photo 对象
@State private var isLivePhoto: Bool = false       // 是否为 Live Photo
@State private var livePhotoVideoURL: URL?         // Live Photo 的视频文件 URL
@State private var livePhotoImageData: Data?       // Live Photo 的图片数据
```

#### 核心函数

##### `loadSelectedPhoto()`
- 加载选中的照片
- 自动检测是普通照片还是 Live Photo
- 调用相应的处理逻辑

##### `extractLivePhotoResources()`
- 提取 Live Photo 的图片和视频资源
- 使用 PHImageManager 获取资源
- 需要相册访问权限

##### `resetPhotoStates()`
- 重置所有照片相关状态
- 在选择新照片前清理旧数据

#### LivePhotoView 组件
```swift
struct LivePhotoView: UIViewRepresentable {
    let livePhoto: PHLivePhoto
    // 使用 PHLivePhotoView 在 SwiftUI 中显示 Live Photo
}
```

## API 使用说明

### 1. PhotosPicker 配置
```swift
PhotosPicker("选择照片/Live Photo", 
            selection: $selectedPhotoItem,
            matching: .any(of: [.images, .livePhotos]))
```

### 2. 加载 Live Photo
```swift
// 尝试加载为 PHLivePhoto
if let livePhoto = try? await selectedPhotoItem.loadTransferable(type: PHLivePhoto.self) {
    // 成功加载 Live Photo
}
```

### 3. 获取 PHAsset
```swift
let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [assetIdentifier], options: nil)
guard let asset = fetchResult.firstObject else { return }
```

### 4. 提取图片资源
```swift
let imageManager = PHImageManager.default()
let imageOptions = PHImageRequestOptions()
imageOptions.deliveryMode = .highQualityFormat
imageOptions.isNetworkAccessAllowed = true

imageManager.requestImageDataAndOrientation(for: asset, options: imageOptions) { data, _, _, _ in
    if let data = data {
        // 图片数据
    }
}
```

### 5. 提取视频资源
```swift
let videoOptions = PHVideoRequestOptions()
videoOptions.deliveryMode = .highQualityFormat

imageManager.requestAVAsset(forVideo: asset, options: videoOptions) { avAsset, _, _ in
    if let urlAsset = avAsset as? AVURLAsset {
        let videoURL = urlAsset.url
        // 视频文件 URL
    }
}
```

## 扩展功能建议

### 1. 上传 Live Photo 的两个文件
如果需要上传完整的 Live Photo，可以：
```swift
// 上传图片部分（已有）
if let imageData = livePhotoImageData {
    await uploadImage(imageData: imageData)
}

// 上传视频部分（需要添加）
if let videoURL = livePhotoVideoURL {
    await uploadVideo(videoURL: videoURL)
}
```

### 2. 保存 Live Photo 到本地
```swift
func saveLivePhotoToFiles() {
    // 保存图片文件
    // 保存视频文件
    // 可以使用 FileManager 操作
}
```

### 3. 转换 Live Photo 为 GIF
可以使用第三方库将 Live Photo 转换为 GIF 格式：
- `SwiftGif`
- `Regift`

## 调试信息

应用会在控制台输出详细的调试信息：
- ✅ 成功加载 Live Photo
- ✅ 成功加载普通照片
- ✅ 提取 Live Photo 图片资源成功，大小: xxx 字节
- ✅ 提取 Live Photo 视频资源成功: /path/to/video.mov
- ❌ 各种错误信息

## 注意事项

1. **权限问题**: 确保在 Info.plist 中添加了相册访问权限说明
2. **iCloud 照片**: 如果照片存储在 iCloud 中，`isNetworkAccessAllowed = true` 允许从 iCloud 下载
3. **性能优化**: Live Photo 的视频文件可能较大，注意内存使用
4. **真机测试**: Live Photo 功能建议在真机上测试，模拟器可能有限制

## 测试建议

1. 使用 iPhone 拍摄几张 Live Photo
2. 在应用中选择 Live Photo
3. 观察控制台输出
4. 检查是否正确显示动画
5. 验证图片和视频资源是否成功提取

## 常见问题

### Q: 为什么 Live Photo 不显示？
A: 检查：
- Info.plist 中是否添加了权限说明
- 是否授予了相册访问权限
- 控制台是否有错误信息

### Q: 为什么提示"无法获取 asset identifier"？
A: 这是正常的！从 iOS 16 开始，PhotosPicker 可能不提供 asset identifier。代码已经实现了多重备用方案：
1. 首先尝试使用 asset identifier（如果可用）
2. 如果不可用，会自动使用 PHAssetResource 直接提取
3. 使用 `PHAssetResource.assetResources(for:)` 获取 Live Photo 的所有资源
4. 分别提取图片（.photo）和视频（.pairedVideo）资源到临时文件
5. 自动清理临时文件，避免占用存储空间

### Q: 如何获取视频文件的实际数据？
A: 使用 `livePhotoVideoURL` 可以读取视频文件：
```swift
if let videoURL = livePhotoVideoURL {
    let videoData = try? Data(contentsOf: videoURL)
}
```

### Q: 上传功能支持 Live Photo 吗？
A: 当前版本上传的是 Live Photo 的图片部分。如果需要上传视频部分，需要添加额外的上传逻辑。

## 相关文档

- [Apple PhotoKit 文档](https://developer.apple.com/documentation/photokit)
- [PHLivePhoto 文档](https://developer.apple.com/documentation/photokit/phlivephoto)
- [PHLivePhotoView 文档](https://developer.apple.com/documentation/photokit/phlivephotoview)

