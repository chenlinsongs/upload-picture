# 🔧 API路径修复说明

## 问题描述

**错误信息**: "加载相册库失败:服务器响应无效"

**原因**: 客户端和服务端的API路径不匹配

---

## 🔍 路径对比

### ❌ 修复前

| 位置 | 路径 |
|------|------|
| 服务端Controller | `/image/roots` |
| 客户端调用 | `/api/roots` ❌ |

因为服务端Controller定义：
```java
@RequestMapping("/image")  // 基础路径
@GetMapping("/roots")      // 相对路径
// 完整路径：/image/roots
```

---

## ✅ 修复后

所有API路径统一为 `/image/xxx`：

| API | 路径 |
|-----|------|
| 获取根目录列表 | `/image/roots` |
| 浏览文件夹 | `/image/roots/{rootId}/browse` |
| 获取缩略图 | `/image/roots/{rootId}/thumbnail/{fileId}` |
| 下载原图 | `/image/roots/{rootId}/download/{fileId}` |

---

## 📝 已修改的文件

### 客户端（iOS）

**ServerMediaService.swift** - 4处修改：

```swift
// ✅ 修复1
let url = URL(string: "\(baseURL)/image/roots")!

// ✅ 修复2
string: "\(baseURL)/image/roots/\(rootId)/browse"

// ✅ 修复3
string: "\(baseURL)/image/roots/\(rootId)/thumbnail/\(fileId)"

// ✅ 修复4
string: "\(baseURL)/image/roots/\(rootId)/download/\(fileId)"
```

### 服务端（Java）

**FileBrowseService.java** - 2处修改：

```java
// ✅ 修复1（图片）
item.setThumbnailUrl("/image/roots/" + rootId + "/thumbnail/" + id);
item.setFullUrl("/image/roots/" + rootId + "/download/" + id);

// ✅ 修复2（视频）
item.setThumbnailUrl("/image/roots/" + rootId + "/thumbnail/" + id);
item.setFullUrl("/image/roots/" + rootId + "/download/" + id);
```

---

## 🧪 测试步骤

### 1. 重启Java服务端

```bash
1. 在JavaFx界面关闭服务
2. 重新启动服务
```

⚠️ **重要**：修改代码后必须重启服务！

### 2. iOS客户端重新运行

```bash
1. 在Xcode中停止运行 (⌘ + .)
2. 重新编译运行 (⌘ + R)
```

### 3. 测试流程

```
1. 打开App
2. 在"上传"Tab选择服务器
3. 切换到"浏览"Tab
4. 应该能看到根目录列表了！✅
```

---

## 🔍 调试技巧

### 如果还是失败，检查日志

#### 服务端日志
在IntelliJ IDEA的控制台查看：
```
INFO  c.t.d.t.C.ImageUploadController - 返回 X 个媒体根目录
```

#### iOS客户端日志
在Xcode控制台查看：
```
加载相册库失败: ...
```

### 使用浏览器测试API

在浏览器中访问：
```
http://localhost:49153/image/roots
```

应该返回JSON：
```json
{
  "success": true,
  "data": {
    "roots": [...]
  }
}
```

---

## 📡 完整API路径清单

### 上传相关（原有）

```
POST /image/upload              - 上传单张图片
POST /image/upload-video        - 上传视频
POST /image/upload-livephoto    - 上传Live Photo
POST /image/check-exists        - 检查文件是否存在
GET  /image/server-info         - 获取服务器信息
```

### 浏览相关（新增）

```
GET  /image/roots                           - 获取所有根目录
GET  /image/roots/{rootId}/browse?path=xxx  - 浏览文件夹
GET  /image/roots/{rootId}/thumbnail/{id}   - 获取缩略图
GET  /image/roots/{rootId}/download/{id}    - 下载原图
```

---

## ✅ 修复完成

所有API路径已统一为 `/image/` 前缀，与现有的上传接口保持一致！

**现在重启服务端和客户端，应该就能正常工作了！** 🚀

---

**修复时间**: 2025-12-07  
**问题**: API路径不匹配  
**解决**: 统一使用 `/image/` 前缀  
**状态**: ✅ 已修复




