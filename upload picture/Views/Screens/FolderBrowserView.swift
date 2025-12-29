import SwiftUI

struct FolderBrowserView: View {
    @ObservedObject var viewModel: ServerBrowserViewModel
    
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 面包屑导航
                if !viewModel.breadcrumbs.isEmpty {
                    BreadcrumbNavigationView(
                        breadcrumbs: viewModel.breadcrumbs,
                        onTapCrumb: { crumb in
                            if crumb.isRoot {
                                viewModel.deselectRoot()
                            } else {
                                viewModel.navigateTo(path: crumb.path)
                            }
                        }
                    )
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(.systemBackground))
                    
                    Divider()
                }
                
                // 主内容区域
                if viewModel.isLoading {
                    Spacer()
                    ProgressView("加载中...")
                    Spacer()
                } else if viewModel.folders.isEmpty && viewModel.files.isEmpty {
                    Spacer()
                    EmptyStateView(
                        icon: "folder.badge.questionmark",
                        message: "此文件夹为空"
                    )
                    Spacer()
                } else {
                    ScrollView {
                        VStack(spacing: 20) {
                            // 文件夹区域
                            if !viewModel.folders.isEmpty {
                                FolderSectionView(
                                    folders: viewModel.folders,
                                    onSelectFolder: { folder in
                                        viewModel.enterFolder(folder)
                                    }
                                )
                                .padding(.horizontal, 16)
                            }
                            
                            // 媒体文件区域
                            if !viewModel.files.isEmpty {
                                MediaSectionView(
                                    files: viewModel.files,
                                    viewModel: viewModel,
                                    onSelectFile: { file in
                                        viewModel.previewFile(file)
                                    }
                                )
                            }
                        }
                        .padding(.vertical, 16)
                    }
                }
            }
            .navigationTitle(viewModel.selectedRoot?.name ?? "浏览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if viewModel.canGoBack {
                        Button {
                            viewModel.goBack()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                Text("返回")
                            }
                        }
                    } else {
                        Button {
                            viewModel.deselectRoot()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                Text("相册库")
                            }
                        }
                    }
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task {
                            await viewModel.refresh()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(viewModel.isLoading)
                }
            }
            .sheet(item: $viewModel.selectedFile) { file in
                MediaPreviewView(file: file, viewModel: viewModel)
            }
        }
    }
}

// MARK: - 媒体预览视图
struct MediaPreviewView: View {
    let file: FileSystemItem
    @ObservedObject var viewModel: ServerBrowserViewModel
    @Environment(\.dismiss) var dismiss
    
    @State private var loadProgress: Double = 0
    @State private var imageData: Data?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var downloadedBytes: Int64 = 0
    @State private var totalBytes: Int64 = 0
    @State private var downloadSpeed: Double = 0
    
    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                
                if isLoading {
                    VStack(spacing: 20) {
                        ProgressView(value: loadProgress) {
                            Text("加载中...")
                                .foregroundColor(.white)
                        }
                        .progressViewStyle(.linear)
                        .frame(width: 200)
                        
                        if totalBytes > 0 {
                            Text("\(formatBytes(downloadedBytes)) / \(formatBytes(totalBytes))")
                                .font(.caption)
                                .foregroundColor(.gray)
                            
                            if downloadSpeed > 0 {
                                Text("\(formatSpeed(downloadSpeed))")
                                    .font(.caption)
                                    .foregroundColor(.gray)
                            }
                        }
                    }
                } else if let error = errorMessage {
                    VStack(spacing: 16) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.largeTitle)
                            .foregroundColor(.yellow)
                        Text(error)
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                } else if let data = imageData {
                    switch file.type {
                    case .image:
                        if let uiImage = UIImage(data: data) {
                            Image(uiImage: uiImage)
                                .resizable()
                                .scaledToFit()
                        }
                    case .video:
                        // 视频需要专门的播放器
                        Text("视频预览")
                            .foregroundColor(.white)
                    case .livePhoto:
                        if let uiImage = UIImage(data: data) {
                            Image(uiImage: uiImage)
                                .resizable()
                                .scaledToFit()
                        }
                    case .folder:
                        EmptyView()
                    }
                }
            }
            .navigationTitle(file.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black.opacity(0.8), for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") {
                        dismiss()
                    }
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    if let data = imageData {
                        Button {
                            saveToPhotos(data: data)
                        } label: {
                            Image(systemName: "square.and.arrow.down")
                        }
                    }
                }
            }
            .task {
                await loadContent()
            }
        }
    }
    
    private func loadContent() async {
        isLoading = true
        errorMessage = nil
        
        do {
            let data = try await viewModel.loadFullImage(
                file: file,
                progressHandler: { progress in
                    loadProgress = progress
                },
                detailHandler: { downloaded, total, speed in
                    downloadedBytes = downloaded
                    totalBytes = total
                    downloadSpeed = speed
                }
            )
            imageData = data
        } catch {
            errorMessage = error.localizedDescription
        }
        
        isLoading = false
    }
    
    private func saveToPhotos(data: Data) {
        Task {
            await viewModel.saveToPhotoLibraryDirect(
                data: data,
                fileName: file.name,
                fileType: file.type
            )
        }
    }
    
    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
    
    private func formatSpeed(_ bytesPerSecond: Double) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return "\(formatter.string(fromByteCount: Int64(bytesPerSecond)))/s"
    }
}
