import SwiftUI
import PhotosUI // 导入 PhotosUI 框架
import Photos // 导入 Photos 框架用于处理 Live Photo
import AVFoundation // 导入 AVFoundation 用于处理视频

struct ContentView: View {
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var selectedImage: Image?
    @State private var imageData: Data?
    @State private var uploadStatus: String = "未开始上传"
    
    // Live Photo 相关状态
    @State private var livePhoto: PHLivePhoto?
    @State private var isLivePhoto: Bool = false
    @State private var livePhotoVideoURL: URL?
    @State private var livePhotoImageData: Data?
    
    // 替换为您的服务器上传接口URL
    private let serverURL = URL(string: "http://192.168.18.217:8082/image/upload")!
    
    var body: some View {
        VStack {
            // 显示选中的照片或Live Photo
            if isLivePhoto, let livePhoto = livePhoto {
                // 显示 Live Photo
                LivePhotoView(livePhoto: livePhoto)
                    .frame(width: 300, height: 300)
                    .cornerRadius(10)
                
                Text("📸 Live Photo")
                    .font(.caption)
                    .foregroundColor(.blue)
            } else if let selectedImage = selectedImage {
                selectedImage
                    .resizable()
                    .scaledToFit()
                    .frame(width: 300, height: 300)
                
                Text("📷 静态照片")
                    .font(.caption)
                    .foregroundColor(.gray)
            } else {
                Image(systemName: "photo.on.rectangle.angled")
                    .imageScale(.large)
                    .foregroundStyle(.tint)
                Text("选择一张照片或Live Photo")
            }
            
            // 支持选择包括 Live Photo 在内的照片
            PhotosPicker("选择照片/Live Photo", 
                        selection: $selectedPhotoItem,
                        matching: .any(of: [.images, .livePhotos]))
                .padding(.top)
            
            Button("上传图片") {
                if let data = imageData {
                    uploadStatus = "开始上传..."
                    Task {
                        await uploadImage(imageData: data)
                    }
                } else {
                    uploadStatus = "请先选择一张图片"
                }
            }
            .padding()
            .buttonStyle(.borderedProminent)
            .disabled(imageData == nil) // 如果没有图片数据，则禁用上传按钮
            
            Text(uploadStatus)
                .padding()
        }
        .padding()
        // 当 selectedPhotoItem 发生变化时，异步加载 Data 和 Image
        .onChange(of: selectedPhotoItem) {
            Task {
                await loadSelectedPhoto()
            }
        }
    }
    
    // 加载选中的照片（可能是普通照片或 Live Photo）
    private func loadSelectedPhoto() async {
        guard let selectedPhotoItem = selectedPhotoItem else {
            resetPhotoStates()
            return
        }
        
        // 首先尝试加载为 Live Photo
        if let livePhoto = try? await selectedPhotoItem.loadTransferable(type: PHLivePhoto.self) {
            // 这是一个 Live Photo
            self.livePhoto = livePhoto
            self.isLivePhoto = true
            print("✅ 成功加载 Live Photo")
            
            // 获取 Live Photo 的资源（图片和视频）
            await extractLivePhotoResources()
            
        } else if let data = try? await selectedPhotoItem.loadTransferable(type: Data.self) {
            // 这是一个普通照片
            self.isLivePhoto = false
            self.livePhoto = nil
            self.imageData = data
            
            if let uiImage = UIImage(data: data) {
                self.selectedImage = Image(uiImage: uiImage)
                print("✅ 成功加载普通照片")
            } else {
                print("❌ 无法将 Data 转换为 UIImage")
                self.selectedImage = nil
            }
        } else {
            print("❌ 加载照片失败")
            resetPhotoStates()
        }
    }
    
    // 提取 Live Photo 的图片和视频资源
    private func extractLivePhotoResources() async {
        guard let photoItem = selectedPhotoItem else { return }
        
        // 方法1: 尝试通过 asset identifier 获取（如果可用）
        if let assetIdentifier = photoItem.itemIdentifier {
            print("🔍 使用 asset identifier 方式提取资源")
            await extractResourcesViaAsset(assetIdentifier: assetIdentifier)
        } else {
            // 方法2: 使用 PHLivePhoto 资源直接提取
            print("🔍 使用 PHLivePhoto 资源方式提取")
            await extractResourcesDirectly()
        }
    }
    
    // 通过 Asset Identifier 提取资源
    private func extractResourcesViaAsset(assetIdentifier: String) async {
        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [assetIdentifier], options: nil)
        guard let asset = fetchResult.firstObject else {
            print("❌ 无法获取 PHAsset")
            await extractResourcesDirectly() // 降级到直接提取方式
            return
        }
        
        // 检查是否有相册访问权限
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status != .authorized {
            print("⚠️ 需要相册访问权限来读取 Live Photo 资源")
            let newStatus = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            if newStatus != .authorized {
                print("❌ 未授予相册访问权限")
                await extractResourcesDirectly() // 降级到直接提取方式
                return
            }
        }
        
        // 获取 Live Photo 的图片资源
        let imageManager = PHImageManager.default()
        let imageOptions = PHImageRequestOptions()
        imageOptions.isSynchronous = false
        imageOptions.deliveryMode = .highQualityFormat
        imageOptions.isNetworkAccessAllowed = true
        
        imageManager.requestImageDataAndOrientation(for: asset, options: imageOptions) { data, _, _, _ in
            if let data = data {
                self.livePhotoImageData = data
                if let uiImage = UIImage(data: data) {
                    self.selectedImage = Image(uiImage: uiImage)
                }
                self.imageData = data
                print("✅ 提取 Live Photo 图片资源成功，大小: \(data.count) 字节")
            } else {
                print("⚠️ 通过 Asset 方式提取图片失败，尝试其他方式")
            }
        }
        
        // 获取 Live Photo 的视频资源
        let videoOptions = PHVideoRequestOptions()
        videoOptions.isNetworkAccessAllowed = true
        videoOptions.deliveryMode = .highQualityFormat
        
        imageManager.requestAVAsset(forVideo: asset, options: videoOptions) { avAsset, _, _ in
            if let urlAsset = avAsset as? AVURLAsset {
                self.livePhotoVideoURL = urlAsset.url
                print("✅ 提取 Live Photo 视频资源成功: \(urlAsset.url.path)")
            } else {
                print("❌ 无法提取 Live Photo 视频资源")
            }
        }
    }
    
    // 直接从 PhotosPickerItem 提取资源（备用方案）
    private func extractResourcesDirectly() async {
        guard let photoItem = selectedPhotoItem else { return }
        
        // 提取图片数据
        if let imageData = try? await photoItem.loadTransferable(type: Data.self) {
            self.livePhotoImageData = imageData
            self.imageData = imageData
            
            if let uiImage = UIImage(data: imageData) {
                self.selectedImage = Image(uiImage: uiImage)
            }
            print("✅ 直接提取 Live Photo 图片资源成功，大小: \(imageData.count) 字节")
        } else {
            print("⚠️ 无法直接提取图片数据")
        }
        
        // 尝试导出 Live Photo 到临时文件
        if let livePhoto = self.livePhoto {
            await exportLivePhotoToTemporaryFiles(livePhoto: livePhoto)
        }
    }
    
    // 将 Live Photo 导出到临时文件
    private func exportLivePhotoToTemporaryFiles(livePhoto: PHLivePhoto) async {
        print("📦 尝试将 Live Photo 导出到临时文件...")
        
        // 使用 PHAssetResource 获取资源
        let resources = PHAssetResource.assetResources(for: livePhoto)
        
        for resource in resources {
            let resourceType = resource.type
            print("📄 发现资源类型: \(resourceType.rawValue)")
            
            if resourceType == .photo {
                // 这是图片资源
                await extractPhotoResource(resource: resource)
            } else if resourceType == .pairedVideo {
                // 这是配对的视频资源
                await extractVideoResource(resource: resource)
            }
        }
    }
    
    // 提取照片资源
    private func extractPhotoResource(resource: PHAssetResource) async {
        let tempImageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("livephoto_image_\(UUID().uuidString)")
            .appendingPathExtension(resource.uniformTypeIdentifier.split(separator: ".").last.map(String.init) ?? "heic")
        
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        
        await withCheckedContinuation { continuation in
            PHAssetResourceManager.default().writeData(for: resource, toFile: tempImageURL, options: options) { error in
                if let error = error {
                    print("❌ 提取图片资源失败: \(error.localizedDescription)")
                } else {
                    if let imageData = try? Data(contentsOf: tempImageURL) {
                        DispatchQueue.main.async {
                            self.livePhotoImageData = imageData
                            self.imageData = imageData
                            if let uiImage = UIImage(data: imageData) {
                                self.selectedImage = Image(uiImage: uiImage)
                            }
                        }
                        print("✅ 提取 Live Photo 图片资源成功，大小: \(imageData.count) 字节")
                    }
                    // 清理临时文件
                    try? FileManager.default.removeItem(at: tempImageURL)
                }
                continuation.resume()
            }
        }
    }
    
    // 提取视频资源
    private func extractVideoResource(resource: PHAssetResource) async {
        let tempVideoURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("livephoto_video_\(UUID().uuidString).mov")
        
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        
        await withCheckedContinuation { continuation in
            PHAssetResourceManager.default().writeData(for: resource, toFile: tempVideoURL, options: options) { error in
                if let error = error {
                    print("❌ 提取视频资源失败: \(error.localizedDescription)")
                } else {
                    DispatchQueue.main.async {
                        self.livePhotoVideoURL = tempVideoURL
                    }
                    print("✅ 提取 Live Photo 视频资源成功: \(tempVideoURL.path)")
                    print("📹 视频文件大小: \((try? FileManager.default.attributesOfItem(atPath: tempVideoURL.path)[.size] as? Int64) ?? 0) 字节")
                }
                continuation.resume()
            }
        }
    }
    
    // 重置照片状态
    private func resetPhotoStates() {
        // 清理临时视频文件
        if let videoURL = self.livePhotoVideoURL,
           videoURL.path.contains(FileManager.default.temporaryDirectory.path) {
            try? FileManager.default.removeItem(at: videoURL)
            print("🗑️ 清理临时视频文件")
        }
        
        self.imageData = nil
        self.selectedImage = nil
        self.livePhoto = nil
        self.isLivePhoto = false
        self.livePhotoVideoURL = nil
        self.livePhotoImageData = nil
    }
    
    // 异步上传图片函数
    private func uploadImage(imageData: Data) async {
        let boundary = UUID().uuidString
        var request = URLRequest(url: serverURL)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        
        var body = Data()
        
        // 添加 multipart/form-data 的头部
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"image.jpg\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        
        // 添加图片数据
        body.append(imageData)
        body.append("\r\n".data(using: .utf8)!)
        
        // 添加结束边界
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        
        request.httpBody = body
        
        do {
            let (data, response) = try await URLSession.shared.upload(for: request, from: body)
            
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                let error = String(data: data, encoding: .utf8) ?? "未知错误"
                throw URLError(.badServerResponse, userInfo: ["message": error])
            }
            
            // 解析服务器响应
            let responseString = String(data: data, encoding: .utf8) ?? "无法解析响应"
            print("上传成功，服务器响应: \(responseString)")
            uploadStatus = "上传成功！"
        } catch {
            print("上传失败: \(error.localizedDescription)")
            uploadStatus = "上传失败: \(error.localizedDescription)"
        }
    }
}

#Preview {
    ContentView()
}

// MARK: - LivePhotoView
// 使用 UIViewRepresentable 包装 PHLivePhotoView 以在 SwiftUI 中显示 Live Photo
struct LivePhotoView: UIViewRepresentable {
    let livePhoto: PHLivePhoto
    
    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.livePhoto = livePhoto
        view.startPlayback(with: .hint) // 自动播放提示动画
        return view
    }
    
    func updateUIView(_ uiView: PHLivePhotoView, context: Context) {
        uiView.livePhoto = livePhoto
    }
}
