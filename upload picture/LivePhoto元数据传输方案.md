# Live Photo 完整元数据传输方案

## 概述

为 Live Photo 上传实现了完整的元数据传输功能，确保图片和视频两部分的所有元数据都能准确传递到服务器。

## 核心特性

### 1. 完整元数据结构

创建了 `LivePhotoCompleteMetadata` 结构来封装 Live Photo 的完整元数据：

```swift
struct LivePhotoCompleteMetadata: Codable {
    let imageMetadata: EXIFHelper.CompleteMetadata     // 图片元数据
    let videoMetadata: VideoMetadataHelper.CompleteMetadata  // 视频元数据
}
```

#### 图片元数据包含：
- 文件大小和真实创建时间（从 PHAsset 获取）
- 图片尺寸、方向
- EXIF 拍摄时间信息
- GPS 位置信息（经纬度、海拔）
- 相机信息（制造商、型号、镜头）
- 拍摄参数（光圈、曝光时间、ISO、焦距、闪光灯）
- 颜色空间和 DPI 信息
- 软件版本
- 完整 EXIF 字典数据

#### 视频元数据包含：
- 时长、文件大小、真实创建时间
- 视频轨道信息（分辨率、编解码器、比特率、帧率）
- 音频轨道信息（编解码器、比特率、声道数、采样率）
- GPS 位置信息
- 设备信息（制造商、型号、软件版本）
- QuickTime 元数据字典
- 可用的元数据格式列表

### 2. 元数据提取

使用两个 Helper 类来提取元数据：

```swift
// 提取图片元数据
let imageMetadata = EXIFHelper.extractCompleteMetadata(
    from: imageData, 
    asset: imageAsset  // 🔑 传入 PHAsset 以获取真实创建时间
)

// 提取视频元数据
let videoMetadata = VideoMetadataHelper.extractCompleteMetadata(
    from: videoURL, 
    asset: videoAsset  // 🔑 传入 PHAsset 以获取真实创建时间
)

// 合并为 Live Photo 元数据
let livePhotoMetadata = LivePhotoCompleteMetadata(
    imageMetadata: imageMetadata,
    videoMetadata: videoMetadata
)
```

**关键点**：Live Photo 的图片和视频部分来自同一个 PHAsset，因此 `imageAsset` 和 `videoAsset` 是同一个对象。

### 3. JSON 序列化

元数据被序列化为格式化的 JSON：

```swift
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
let metadataData = try encoder.encode(livePhotoMetadata)
```

### 4. 流式上传集成

修改了 `LivePhotoMultipartInputStream` 类，新增对元数据的支持：

```swift
class LivePhotoMultipartInputStream: InputStream {
    private enum StreamState {
        case imageHeader      // 图片头部
        case imageData        // 图片数据
        case videoHeader      // 视频头部
        case videoData        // 视频数据（流式读取）
        case typeField        // 类型字段
        case metadataHeader   // 🆕 元数据头部
        case metadataData     // 🆕 元数据内容
        case footer          // 结束标记
    }
    
    init(imageData: Data, 
         videoURL: URL, 
         boundary: String, 
         imageFileName: String, 
         videoFileName: String,
         metadata: Data? = nil) {  // 🆕 元数据参数
        // ...
    }
}
```

## multipart/form-data 格式

上传的数据包含 4 个部分：

```
--boundary
Content-Disposition: form-data; name="image"; filename="livephoto.heic"
Content-Type: image/heic

[图片二进制数据]
--boundary
Content-Disposition: form-data; name="video"; filename="livephoto.mov"
Content-Type: video/quicktime

[视频二进制数据 - 流式读取]
--boundary
Content-Disposition: form-data; name="type"

livephoto
--boundary
Content-Disposition: form-data; name="metadata"
Content-Type: application/json

{
  "imageMetadata": {
    "fileSize": 1234567,
    "creationDate": "2024-01-15T13:36:37.000Z",
    "pixelWidth": 4032,
    "pixelHeight": 3024,
    "gpsLatitude": 37.7749,
    "gpsLongitude": -122.4194,
    "make": "Apple",
    "model": "iPhone 15 Pro",
    // ... 更多图片元数据
  },
  "videoMetadata": {
    "duration": 1.5,
    "fileSize": 2345678,
    "creationDate": "2024-01-15T13:36:37.000Z",
    "videoWidth": 1920,
    "videoHeight": 1080,
    "videoCodec": "hvc1",
    "gpsLatitude": 37.7749,
    "gpsLongitude": -122.4194,
    // ... 更多视频元数据
  }
}
--boundary--
```

## 使用方法

### 单个 Live Photo 上传

```swift
try await uploadSingleLivePhoto(
    imageData: imageData,
    videoURL: videoURL,
    fileName: "livephoto",
    imageAsset: asset,  // 🔑 传入同一个 PHAsset
    videoAsset: asset   // 🔑 传入同一个 PHAsset
) { progress, speed, uploaded, total, estimatedTime, elapsed in
    // 进度回调
}
```

### 批量上传

批量上传中，`MediaItem` 自动保存了 `asset` 字段：

```swift
case .livePhoto:
    if let imageData = uploadItem.livePhotoImageData,
       let videoURL = uploadItem.livePhotoVideoURL {
        try await self.uploadSingleLivePhoto(
            imageData: imageData,
            videoURL: videoURL,
            fileName: uploadItem.fileName,
            imageAsset: uploadItem.asset,  // 从 MediaItem 获取
            videoAsset: uploadItem.asset   // 从 MediaItem 获取
        ) { ... }
    }
```

## 服务端接收

服务端可以这样接收和解析数据：

### Node.js (Express + Multer)

```javascript
const multer = require('multer');
const upload = multer({ dest: 'uploads/' });

app.post('/upload-livephoto', 
    upload.fields([
        { name: 'image', maxCount: 1 },
        { name: 'video', maxCount: 1 }
    ]),
    (req, res) => {
        const imageFile = req.files['image'][0];
        const videoFile = req.files['video'][0];
        const type = req.body.type;  // "livephoto"
        
        // 🔑 解析元数据
        const metadata = JSON.parse(req.body.metadata);
        
        console.log('图片元数据:', metadata.imageMetadata);
        console.log('  - 创建时间:', metadata.imageMetadata.creationDate);
        console.log('  - GPS位置:', 
            metadata.imageMetadata.gpsLatitude, 
            metadata.imageMetadata.gpsLongitude);
        console.log('  - 相机:', metadata.imageMetadata.make, 
            metadata.imageMetadata.model);
        
        console.log('视频元数据:', metadata.videoMetadata);
        console.log('  - 时长:', metadata.videoMetadata.duration);
        console.log('  - 分辨率:', 
            metadata.videoMetadata.videoWidth + 'x' + 
            metadata.videoMetadata.videoHeight);
        console.log('  - 编解码器:', metadata.videoMetadata.videoCodec);
        
        res.json({ success: true });
    }
);
```

### Python (Flask)

```python
from flask import Flask, request
import json

@app.route('/upload-livephoto', methods=['POST'])
def upload_livephoto():
    image_file = request.files['image']
    video_file = request.files['video']
    type_field = request.form['type']  # "livephoto"
    
    # 🔑 解析元数据
    metadata = json.loads(request.form['metadata'])
    
    image_meta = metadata['imageMetadata']
    video_meta = metadata['videoMetadata']
    
    print(f"图片创建时间: {image_meta['creationDate']}")
    print(f"图片GPS: {image_meta.get('gpsLatitude')}, {image_meta.get('gpsLongitude')}")
    print(f"视频时长: {video_meta['duration']}秒")
    print(f"视频分辨率: {video_meta['videoWidth']}x{video_meta['videoHeight']}")
    
    return {'success': True}
```

## 技术要点

### 1. PHAsset 管理

- 在 `ContentView` 中添加了 `@State private var selectedAsset: PHAsset?`
- 在 `extractResourcesViaAsset` 中保存当前选中的 PHAsset
- 在 `resetPhotoStates` 中重置 selectedAsset

### 2. 内存优化

- 图片数据：使用 `Data` 对象（因为通常较小）
- 视频数据：使用流式读取（避免一次性加载到内存）
- 元数据：序列化后的 JSON 通常很小（几 KB），直接作为 `Data`

### 3. 数据完整性

- ✅ 图片包含完整 EXIF 数据
- ✅ 视频包含完整 QuickTime 元数据
- ✅ 真实创建时间来自 PHAsset（不是临时文件时间）
- ✅ GPS 位置信息完整保留
- ✅ 设备和拍摄参数完整保留

## 验证方法

### 客户端验证

```swift
// 上传前会自动打印元数据预览
📤 上传 Live Photo（流式+完整元数据）: 图片=1234567字节, 视频=2345678字节
   ✅ Live Photo图片包含EXIF数据
   ✅ Live Photo视频包含元数据
   📊 Live Photo完整元数据（JSON预览）:
   {
     "imageMetadata": {
       "creationDate": "2024-01-15T13:36:37.000Z",
       ...
     },
     "videoMetadata": {
       "creationDate": "2024-01-15T13:36:37.000Z",
       ...
     }
   }
```

### 服务端验证

使用服务端的日志输出验证接收到的元数据是否完整。

## 优势

1. **完整性**：图片和视频的所有元数据都被传输
2. **准确性**：创建时间来自 PHAsset，而非临时文件
3. **标准化**：使用 JSON 格式，易于解析和扩展
4. **高效性**：视频采用流式传输，不占用大量内存
5. **可扩展性**：轻松添加新的元数据字段

## 注意事项

1. **PHAsset 可用性**：
   - 如果 PHAsset 不可用，元数据中的某些字段可能为 `null`
   - 始终检查 `creationDate` 等关键字段是否存在

2. **隐私考虑**：
   - GPS 位置信息可能涉及用户隐私
   - 建议在上传前向用户明确告知并获得同意

3. **服务端存储**：
   - 建议将元数据存储在数据库中，便于后续查询和分析
   - 真实创建时间应存储为数据库的时间字段，而不是文件的修改时间

## 相关文档

- [图片元数据传输方案.md](图片元数据传输方案.md)
- [完整元数据传输方案.md](完整元数据传输方案.md)（视频）
- [EXIF数据保留说明.md](EXIF数据保留说明.md)
- [流式上传优化说明.md](流式上传优化说明.md)

