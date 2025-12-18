import SwiftUI
import AVKit

struct ImageDetailView: View {
    let file: FileSystemItem
    @ObservedObject var viewModel: ServerBrowserViewModel
    @Environment(\.dismiss) var dismiss
    
    @State private var fullImage: Image?
    @State private var videoURL: URL?
    @State private var isLoading = false
    @State private var scale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var isDownloading = false
    @State private var showSuccessAlert = false
    
    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                
                if file.type == .video {
                    // 视频播放器
                    if let url = videoURL {
                        VideoPlayer(player: AVPlayer(url: url))
                            .ignoresSafeArea()
                    } else if isLoading {
                        ProgressView("加载视频中...")
                            .foregroundColor(.white)
                    } else if let thumbnail = file.thumbnailImage {
                        thumbnail
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .blur(radius: 10)
                    }
                } else {
                    // 图片显示
                    if let image = fullImage {
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .scaleEffect(scale)
                            .offset(offset)
                            .gesture(
                                MagnificationGesture()
                                    .onChanged { value in
                                        scale = value
                                    }
                            )
                            .gesture(
                                DragGesture()
                                    .onChanged { value in
                                        offset = value.translation
                                    }
                                    .onEnded { _ in
                                        withAnimation {
                                            offset = .zero
                                        }
                                    }
                            )
                    } else if isLoading {
                        ProgressView("加载中...")
                            .foregroundColor(.white)
                    } else if let thumbnail = file.thumbnailImage {
                        thumbnail
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .blur(radius: 10)
                    }
                }
            }
            .navigationTitle(file.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") {
                        dismiss()
                    }
                    .foregroundColor(.white)
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task {
                            await downloadAndSave()
                        }
                    } label: {
                        if isDownloading {
                            ProgressView()
                                .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        } else {
                            Image(systemName: "square.and.arrow.down")
                        }
                    }
                    .foregroundColor(.white)
                    .disabled(isDownloading)
                }
            }
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black.opacity(0.8), for: .navigationBar)
        }
        .task {
            if file.type == .video {
                await loadVideo()
            } else {
                await loadFullImage()
            }
        }
        .onDisappear {
            // 🔥 重要：清理临时视频文件
            cleanupTempVideo()
        }
        .alert("保存成功", isPresented: $showSuccessAlert) {
            Button("好的", role: .cancel) { }
        } message: {
            Text("\(file.type == .video ? "视频" : "图片")已保存到相册")
        }
    }
    
    private func loadFullImage() async {
        isLoading = true
        defer { isLoading = false }
        
        do {
            // 使用ViewModel提供的下载方法
            let data = try await viewModel.loadFullImage(file: file)
            
            if let uiImage = UIImage(data: data) {
                fullImage = Image(uiImage: uiImage)
            }
        } catch {
            print("加载原图失败: \(error)")
        }
    }
    
    private func loadVideo() async {
        isLoading = true
        defer { isLoading = false }
        
        do {
            // 下载视频数据（会使用缓存）
            let data = try await viewModel.loadFullImage(file: file)
            
            // 写入临时文件（AVPlayer 需要文件 URL）
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(file.name.components(separatedBy: ".").last ?? "mp4")
            
            try data.write(to: tempURL)
            videoURL = tempURL
            
            print("✅ 视频加载成功: \(file.name)")
        } catch {
            print("❌ 加载视频失败: \(error)")
        }
    }
    
    private func cleanupTempVideo() {
        // 清理临时视频文件（如果存在）
        if let url = videoURL {
            try? FileManager.default.removeItem(at: url)
            print("🧹 清理临时视频文件: \(url.lastPathComponent)")
        }
    }
    
    private func downloadAndSave() async {
        isDownloading = true
        defer { isDownloading = false }
        
        await viewModel.downloadFile(file)
        
        // 检查是否有错误
        if viewModel.errorMessage == nil {
            // 下载成功
            showSuccessAlert = true
        }
    }
}

