# 服务器端处理 Live Photo 上传

## 概述

iOS 应用现在支持三种上传模式：
1. **上传图片** - 上传静态图片（JPEG/HEIC）
2. **上传动图** - 上传 Live Photo 的视频部分（MOV 格式）
3. **上传完整 Live Photo** - 同时上传图片和视频

## 上传格式说明

### 1. 上传图片（普通照片或 Live Photo 的图片部分）

**请求格式**：
```
POST /image/upload
Content-Type: multipart/form-data

字段名：file
文件名：image.jpg 或 livephoto.heic
Content-Type: image/jpeg 或 image/heic
```

### 2. 上传动图（Live Photo 的视频部分）

**请求格式**：
```
POST /image/upload
Content-Type: multipart/form-data

字段名：file
文件名：livephoto.mov
Content-Type: video/quicktime
```

**特点**：
- MOV 格式，QuickTime 视频
- 通常 2-3 秒长度
- 包含音频（如果录制时有声音）
- 文件大小通常 1-5MB

### 3. 上传完整 Live Photo（图片 + 视频）

**请求格式**：
```
POST /image/upload
Content-Type: multipart/form-data

字段1：
  name: image
  filename: livephoto.heic
  Content-Type: image/heic
  
字段2：
  name: video
  filename: livephoto.mov
  Content-Type: video/quicktime
  
字段3：
  name: type
  value: livephoto
```

## 服务器端实现示例

### Node.js (Express + Multer)

```javascript
const express = require('express');
const multer = require('multer');
const path = require('path');
const fs = require('fs');

const app = express();

// 配置文件存储
const storage = multer.diskStorage({
  destination: function (req, file, cb) {
    // 根据文件类型存储到不同目录
    if (file.mimetype.startsWith('image/')) {
      cb(null, 'uploads/images/');
    } else if (file.mimetype.startsWith('video/')) {
      cb(null, 'uploads/videos/');
    } else {
      cb(null, 'uploads/');
    }
  },
  filename: function (req, file, cb) {
    // 生成唯一文件名
    const uniqueSuffix = Date.now() + '-' + Math.round(Math.random() * 1E9);
    cb(null, file.fieldname + '-' + uniqueSuffix + path.extname(file.originalname));
  }
});

const upload = multer({ storage: storage });

// 处理单个文件上传（图片或视频）
app.post('/image/upload', upload.single('file'), (req, res) => {
  if (!req.file) {
    return res.status(400).json({ error: '没有上传文件' });
  }
  
  console.log('上传成功:', req.file);
  res.json({
    success: true,
    message: '上传成功',
    filename: req.file.filename,
    path: req.file.path,
    size: req.file.size,
    type: req.file.mimetype
  });
});

// 处理完整 Live Photo 上传（图片 + 视频）
app.post('/livephoto/upload', upload.fields([
  { name: 'image', maxCount: 1 },
  { name: 'video', maxCount: 1 }
]), (req, res) => {
  if (!req.files.image || !req.files.video) {
    return res.status(400).json({ error: '缺少图片或视频文件' });
  }
  
  const imageFile = req.files.image[0];
  const videoFile = req.files.video[0];
  const type = req.body.type; // 'livephoto'
  
  console.log('Live Photo 上传成功:');
  console.log('  图片:', imageFile);
  console.log('  视频:', videoFile);
  console.log('  类型:', type);
  
  // 可以在这里创建 GIF 或其他格式
  // 使用 ffmpeg 等工具处理
  
  res.json({
    success: true,
    message: 'Live Photo 上传成功',
    image: {
      filename: imageFile.filename,
      path: imageFile.path,
      size: imageFile.size
    },
    video: {
      filename: videoFile.filename,
      path: videoFile.path,
      size: videoFile.size
    }
  });
});

app.listen(8082, () => {
  console.log('服务器运行在 http://localhost:8082');
});
```

### Python (Flask)

```python
from flask import Flask, request, jsonify
import os
from werkzeug.utils import secure_filename

app = Flask(__name__)
app.config['UPLOAD_FOLDER'] = 'uploads'
app.config['MAX_CONTENT_LENGTH'] = 50 * 1024 * 1024  # 50MB 限制

# 创建上传目录
os.makedirs('uploads/images', exist_ok=True)
os.makedirs('uploads/videos', exist_ok=True)

@app.route('/image/upload', methods=['POST'])
def upload_file():
    if 'file' not in request.files:
        return jsonify({'error': '没有文件'}), 400
    
    file = request.files['file']
    if file.filename == '':
        return jsonify({'error': '没有选择文件'}), 400
    
    # 根据内容类型保存到不同目录
    if file.content_type.startswith('image/'):
        folder = 'uploads/images'
    elif file.content_type.startswith('video/'):
        folder = 'uploads/videos'
    else:
        folder = 'uploads'
    
    filename = secure_filename(file.filename)
    filepath = os.path.join(folder, filename)
    file.save(filepath)
    
    return jsonify({
        'success': True,
        'message': '上传成功',
        'filename': filename,
        'path': filepath,
        'size': os.path.getsize(filepath),
        'type': file.content_type
    })

@app.route('/livephoto/upload', methods=['POST'])
def upload_livephoto():
    if 'image' not in request.files or 'video' not in request.files:
        return jsonify({'error': '缺少图片或视频文件'}), 400
    
    image_file = request.files['image']
    video_file = request.files['video']
    photo_type = request.form.get('type', '')
    
    # 保存图片
    image_filename = secure_filename(image_file.filename)
    image_path = os.path.join('uploads/images', image_filename)
    image_file.save(image_path)
    
    # 保存视频
    video_filename = secure_filename(video_file.filename)
    video_path = os.path.join('uploads/videos', video_filename)
    video_file.save(video_path)
    
    print(f'Live Photo 上传成功: {photo_type}')
    print(f'  图片: {image_path}')
    print(f'  视频: {video_path}')
    
    return jsonify({
        'success': True,
        'message': 'Live Photo 上传成功',
        'image': {
            'filename': image_filename,
            'path': image_path,
            'size': os.path.getsize(image_path)
        },
        'video': {
            'filename': video_filename,
            'path': video_path,
            'size': os.path.getsize(video_path)
        }
    })

if __name__ == '__main__':
    app.run(host='0.0.0.0', port=8082, debug=True)
```

### Java (Spring Boot)

```java
import org.springframework.web.bind.annotation.*;
import org.springframework.web.multipart.MultipartFile;
import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.HashMap;
import java.util.Map;

@RestController
public class UploadController {
    
    private static final String UPLOAD_DIR = "uploads/";
    
    @PostMapping("/image/upload")
    public Map<String, Object> uploadFile(@RequestParam("file") MultipartFile file) {
        Map<String, Object> response = new HashMap<>();
        
        if (file.isEmpty()) {
            response.put("error", "没有上传文件");
            return response;
        }
        
        try {
            String contentType = file.getContentType();
            String subDir = contentType.startsWith("image/") ? "images/" : "videos/";
            String uploadPath = UPLOAD_DIR + subDir;
            
            // 创建目录
            Files.createDirectories(Paths.get(uploadPath));
            
            // 保存文件
            String filename = System.currentTimeMillis() + "_" + file.getOriginalFilename();
            Path path = Paths.get(uploadPath + filename);
            Files.write(path, file.getBytes());
            
            response.put("success", true);
            response.put("message", "上传成功");
            response.put("filename", filename);
            response.put("path", path.toString());
            response.put("size", file.getSize());
            response.put("type", contentType);
            
        } catch (IOException e) {
            response.put("error", "上传失败: " + e.getMessage());
        }
        
        return response;
    }
    
    @PostMapping("/livephoto/upload")
    public Map<String, Object> uploadLivePhoto(
            @RequestParam("image") MultipartFile image,
            @RequestParam("video") MultipartFile video,
            @RequestParam(value = "type", required = false) String type) {
        
        Map<String, Object> response = new HashMap<>();
        
        if (image.isEmpty() || video.isEmpty()) {
            response.put("error", "缺少图片或视频文件");
            return response;
        }
        
        try {
            // 保存图片
            String imageFilename = System.currentTimeMillis() + "_" + image.getOriginalFilename();
            Path imagePath = Paths.get(UPLOAD_DIR + "images/" + imageFilename);
            Files.createDirectories(imagePath.getParent());
            Files.write(imagePath, image.getBytes());
            
            // 保存视频
            String videoFilename = System.currentTimeMillis() + "_" + video.getOriginalFilename();
            Path videoPath = Paths.get(UPLOAD_DIR + "videos/" + videoFilename);
            Files.createDirectories(videoPath.getParent());
            Files.write(videoPath, video.getBytes());
            
            System.out.println("Live Photo 上传成功: " + type);
            
            Map<String, Object> imageInfo = new HashMap<>();
            imageInfo.put("filename", imageFilename);
            imageInfo.put("path", imagePath.toString());
            imageInfo.put("size", image.getSize());
            
            Map<String, Object> videoInfo = new HashMap<>();
            videoInfo.put("filename", videoFilename);
            videoInfo.put("path", videoPath.toString());
            videoInfo.put("size", video.getSize());
            
            response.put("success", true);
            response.put("message", "Live Photo 上传成功");
            response.put("image", imageInfo);
            response.put("video", videoInfo);
            
        } catch (IOException e) {
            response.put("error", "上传失败: " + e.getMessage());
        }
        
        return response;
    }
}
```

## 将 Live Photo 转换为其他格式

### 1. 转换为 GIF（使用 FFmpeg）

```bash
# 从 MOV 视频生成 GIF
ffmpeg -i livephoto.mov -vf "fps=10,scale=320:-1:flags=lanczos" -c:v gif livephoto.gif

# 高质量 GIF
ffmpeg -i livephoto.mov -vf "fps=15,scale=480:-1:flags=lanczos,split[s0][s1];[s0]palettegen[p];[s1][p]paletteuse" livephoto.gif
```

Node.js 示例：
```javascript
const ffmpeg = require('fluent-ffmpeg');

function convertToGif(videoPath, gifPath) {
  return new Promise((resolve, reject) => {
    ffmpeg(videoPath)
      .outputOptions([
        '-vf', 'fps=10,scale=320:-1:flags=lanczos',
        '-c:v', 'gif'
      ])
      .save(gifPath)
      .on('end', () => resolve(gifPath))
      .on('error', (err) => reject(err));
  });
}
```

### 2. 转换为 MP4（更小的文件）

```bash
ffmpeg -i livephoto.mov -c:v libx264 -crf 23 -preset medium -c:a aac -b:a 128k livephoto.mp4
```

### 3. 转换为 WebP 动画（现代浏览器）

```bash
ffmpeg -i livephoto.mov -vcodec libwebp -lossless 0 -compression_level 6 -q:v 50 -loop 0 -preset picture -an -vsync 0 livephoto.webp
```

## 数据库存储建议

### 表结构示例

```sql
CREATE TABLE live_photos (
    id INT PRIMARY KEY AUTO_INCREMENT,
    user_id INT NOT NULL,
    type ENUM('image', 'video', 'livephoto') NOT NULL,
    image_path VARCHAR(255),
    video_path VARCHAR(255),
    gif_path VARCHAR(255),  -- 转换后的 GIF 路径
    image_size INT,         -- 图片文件大小（字节）
    video_size INT,         -- 视频文件大小（字节）
    duration DECIMAL(5,2),  -- 视频时长（秒）
    width INT,              -- 宽度
    height INT,             -- 高度
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    INDEX idx_user_id (user_id),
    INDEX idx_type (type)
);
```

### 保存示例

```javascript
// 保存完整 Live Photo 记录
db.query(`
  INSERT INTO live_photos 
  (user_id, type, image_path, video_path, image_size, video_size)
  VALUES (?, 'livephoto', ?, ?, ?, ?)
`, [userId, imagePath, videoPath, imageSize, videoSize]);
```

## 前端展示建议

### Web 端显示 Live Photo

1. **默认显示图片，hover 时播放视频**

```html
<div class="live-photo" data-image="path/to/image.jpg" data-video="path/to/video.mov">
  <img src="path/to/image.jpg" alt="Live Photo">
  <video loop muted style="display:none;">
    <source src="path/to/video.mov" type="video/quicktime">
  </video>
</div>

<script>
document.querySelectorAll('.live-photo').forEach(container => {
  const img = container.querySelector('img');
  const video = container.querySelector('video');
  
  container.addEventListener('mouseenter', () => {
    img.style.display = 'none';
    video.style.display = 'block';
    video.play();
  });
  
  container.addEventListener('mouseleave', () => {
    video.pause();
    video.currentTime = 0;
    video.style.display = 'none';
    img.style.display = 'block';
  });
});
</script>
```

2. **使用 GIF（最简单）**

```html
<img src="path/to/livephoto.gif" alt="Live Photo">
```

## 存储优化建议

1. **压缩视频**: 使用 FFmpeg 压缩 MOV 文件
2. **生成缩略图**: 从视频第一帧生成缩略图
3. **CDN 存储**: 将媒体文件存储到 CDN（如阿里云 OSS、AWS S3）
4. **懒加载**: 只有在需要时才加载视频部分
5. **清理策略**: 定期清理未使用的临时文件

## 安全性建议

1. **文件大小限制**: 限制上传文件大小（如 50MB）
2. **文件类型验证**: 验证 MIME 类型
3. **病毒扫描**: 对上传的文件进行病毒扫描
4. **访问控制**: 确保只有授权用户可以访问文件
5. **HTTPS**: 使用 HTTPS 传输敏感数据

## 测试建议

使用 curl 测试上传：

```bash
# 测试上传视频
curl -X POST \
  http://192.168.18.217:8082/image/upload \
  -F "file=@livephoto.mov"

# 测试上传完整 Live Photo
curl -X POST \
  http://192.168.18.217:8082/livephoto/upload \
  -F "image=@livephoto.heic" \
  -F "video=@livephoto.mov" \
  -F "type=livephoto"
```

