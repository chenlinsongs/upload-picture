import SwiftUI
import PhotosUI // 导入 PhotosUI 框架

struct ContentView: View {
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var selectedImage: Image?
    @State private var imageData: Data?
    @State private var uploadStatus: String = "未开始上传"
    
    // 替换为您的服务器上传接口URL
    private let serverURL = URL(string: "http://192.168.18.217:8082/image/upload")!
    
    var body: some View {
        VStack {
            if let selectedImage = selectedImage {
                selectedImage
                    .resizable()
                    .scaledToFit()
                    .frame(width: 300, height: 300)
            } else {
                Image(systemName: "photo.on.rectangle.angled")
                    .imageScale(.large)
                    .foregroundStyle(.tint)
                Text("选择一张照片")
            }
            
            PhotosPicker("选择照片", selection: $selectedPhotoItem, matching: .images)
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
                if let data = try? await selectedPhotoItem?.loadTransferable(type: Data.self) {
                    self.imageData = data // 存储图片数据用于上传
                    
                    // 将 Data 转换为 UIImage，再转换为 SwiftUI Image 用于显示
                    if let uiImage = UIImage(data: data) {
                        self.selectedImage = Image(uiImage: uiImage)
                    } else {
                        print("无法将 Data 转换为 UIImage")
                        self.selectedImage = nil
                    }
                } else {
                    print("加载图片数据失败")
                    self.imageData = nil
                    self.selectedImage = nil
                }
            }
        }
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
