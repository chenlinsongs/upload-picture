import SwiftUI
import Combine
import AVKit

/// 缓存管理视图
struct CacheManagementView: View {
    @StateObject private var viewModel = CacheManagementViewModel()
    @Environment(\.dismiss) private var dismiss
    @State private var showingClearMemoryAlert = false  // 内存缓存确认
    @State private var showingClearAllAlert = false     // 所有缓存确认
    
    var body: some View {
        NavigationView {
            List {
                // 缓存统计
                Section(header: Text("缓存统计")) {
                    HStack {
                        Label("总大小", systemImage: "opticaldiscdrive")
                        Spacer()
                        Text(viewModel.formattedCacheSize)
                            .foregroundColor(.secondary)
                    }
                    
                    HStack {
                        Label("缩略图数量", systemImage: "photo.stack")
                        Spacer()
                        Text("\(viewModel.thumbnailCount) 张")
                            .foregroundColor(.secondary)
                    }
                    
                    HStack {
                        Label("完整图片数量", systemImage: "photo")
                        Spacer()
                        Text("\(viewModel.fullImageCount) 张")
                            .foregroundColor(.secondary)
                    }
                    
                    Button(action: {
                        viewModel.refreshCacheInfo()
                    }) {
                        HStack {
                            Label("刷新统计", systemImage: "arrow.clockwise")
                            Spacer()
                        }
                    }
                }
                
                // 缓存浏览
                Section(header: Text("缓存浏览")) {
                    NavigationLink(destination: CachedImagesBrowserView(cacheType: .thumbnails)) {
                        Label("浏览缩略图", systemImage: "photo.stack.fill")
                    }
                    
                    NavigationLink(destination: CachedImagesBrowserView(cacheType: .fullImages)) {
                        Label("浏览完整图片", systemImage: "photo.fill")
                    }
                }
                
                // 缓存管理
                Section(header: Text("缓存管理")) {
                    Button(action: {
                        showingClearMemoryAlert = true
                    }) {
                        HStack {
                            Label("清除内存缓存", systemImage: "trash")
                                .foregroundColor(.orange)
                            Spacer()
                        }
                    }
                    
                    Button(action: {
                        showingClearAllAlert = true
                    }) {
                        HStack {
                            Label("清除所有缓存", systemImage: "trash.fill")
                                .foregroundColor(.red)
                            Spacer()
                        }
                    }
                }
                
                // 说明
                Section(header: Text("说明")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label {
                            Text("缓存可以加快图片加载速度")
                        } icon: {
                            Image(systemName: "info.circle.fill")
                                .foregroundColor(.blue)
                        }
                        
                        Label {
                            Text("存储空间不足时可以清除缓存")
                        } icon: {
                            Image(systemName: "externaldrive.badge.minus")
                                .foregroundColor(.orange)
                        }
                        
                        Label {
                            Text("清除后重新浏览会自动重建缓存")
                        } icon: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .foregroundColor(.green)
                        }
                    }
                    .font(.caption)
                }
            }
            .navigationTitle("缓存管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
            .alert("确认清除内存缓存", isPresented: $showingClearMemoryAlert) {
                Button("取消", role: .cancel) {}
                Button("清除", role: .destructive) {
                    ThumbnailCache.shared.clearCache()
                    viewModel.refreshCacheInfo()
                }
            } message: {
                Text("这将清除内存中的缩略图缓存。App 重启后会自动失效，通常不需要手动清除。")
            }
            .alert("确认清除所有缓存", isPresented: $showingClearAllAlert) {
                Button("取消", role: .cancel) {}
                Button("清除", role: .destructive) {
                    viewModel.clearAllCache()
                }
            } message: {
                Text("这将删除所有缓存的缩略图和完整图片（约 \(viewModel.formattedCacheSize)）。清除后重新浏览时会自动重建缓存。")
            }
            .onAppear {
                viewModel.refreshCacheInfo()
            }
        }
    }
}

/// 缓存管理视图模型
class CacheManagementViewModel: ObservableObject {
    @Published var cacheSize: Int64 = 0
    @Published var thumbnailCount: Int = 0
    @Published var fullImageCount: Int = 0
    
    private let serverMediaCache = ServerMediaCache()
    
    var formattedCacheSize: String {
        ByteCountFormatter.string(fromByteCount: cacheSize, countStyle: .file)
    }
    
    func refreshCacheInfo() {
        DispatchQueue.global(qos: .userInitiated).async {
            let size = self.serverMediaCache.getCacheSize()
            let thumbCount = self.countFiles(in: "thumbnails")
            let fullCount = self.countFiles(in: "fullImages")
            
            DispatchQueue.main.async {
                self.cacheSize = size
                self.thumbnailCount = thumbCount
                self.fullImageCount = fullCount
            }
        }
    }
    
    func clearAllCache() {
        DispatchQueue.global(qos: .userInitiated).async {
            // 清除内存缓存
            ThumbnailCache.shared.clearCache()
            self.serverMediaCache.clearMemoryCache()
            
            // 清除磁盘缓存
            self.serverMediaCache.clearDiskCache()
            
            DispatchQueue.main.async {
                self.refreshCacheInfo()
                print("✅ 所有缓存已清除")
            }
        }
    }
    
    private func countFiles(in subdirectory: String) -> Int {
        let cacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let targetDir = cacheDir.appendingPathComponent("ServerMedia/\(subdirectory)", isDirectory: true)
        
        guard let enumerator = FileManager.default.enumerator(
            at: targetDir,
            includingPropertiesForKeys: [.isRegularFileKey]
        ) else {
            return 0
        }
        
        var count = 0
        for case let fileURL as URL in enumerator {
            if let resourceValues = try? fileURL.resourceValues(forKeys: [.isRegularFileKey]),
               let isFile = resourceValues.isRegularFile,
               isFile {
                count += 1
            }
        }
        
        return count
    }
}

/// 缓存类型
enum CacheType {
    case thumbnails
    case fullImages
    
    var title: String {
        switch self {
        case .thumbnails: return "缩略图缓存"
        case .fullImages: return "完整图片缓存"
        }
    }
    
    var subdirectory: String {
        switch self {
        case .thumbnails: return "thumbnails"
        case .fullImages: return "fullImages"
        }
    }
}

/// 缓存图片浏览视图
struct CachedImagesBrowserView: View {
    let cacheType: CacheType
    @StateObject private var viewModel: CachedImagesBrowserViewModel
    @State private var selectedImage: CachedImageInfo?
    
    init(cacheType: CacheType) {
        self.cacheType = cacheType
        _viewModel = StateObject(wrappedValue: CachedImagesBrowserViewModel(cacheType: cacheType))
    }
    
    var body: some View {
        Group {
            if viewModel.images.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 60))
                        .foregroundColor(.gray)
                    Text("暂无缓存图片")
                        .font(.headline)
                        .foregroundColor(.secondary)
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: [
                        GridItem(.adaptive(minimum: 100), spacing: 8)
                    ], spacing: 8) {
                        ForEach(viewModel.images) { imageInfo in
                            CachedImageCell(imageInfo: imageInfo)
                                .onTapGesture {
                                    selectedImage = imageInfo
                                }
                        }
                    }
                    .padding()
                }
            }
        }
        .navigationTitle(cacheType.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            viewModel.loadImages()
        }
        .sheet(item: $selectedImage) { imageInfo in
            CachedImageDetailView(imageInfo: imageInfo) {
                // 删除回调：刷新列表
                viewModel.loadImages()
            }
        }
    }
}

/// 缓存图片信息
struct CachedImageInfo: Identifiable {
    let id = UUID()
    let fileName: String
    let fileURL: URL
    let fileSize: Int64
    let modifiedDate: Date
    
    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }
    
    var formattedDate: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: modifiedDate)
    }
    
    /// 判断是否为视频文件（完整图片缓存中的.dat文件）
    var isVideo: Bool {
        // 完整图片缓存中的视频文件也是.dat格式
        // 通过文件大小判断：视频通常较大（>1MB）
        return fileName.hasSuffix(".dat") && fileSize > 1_000_000
    }
}

/// 缓存图片浏览视图模型
class CachedImagesBrowserViewModel: ObservableObject {
    @Published var images: [CachedImageInfo] = []
    let cacheType: CacheType
    
    init(cacheType: CacheType) {
        self.cacheType = cacheType
    }
    
    func loadImages() {
        DispatchQueue.global(qos: .userInitiated).async {
            let cacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            let targetDir = cacheDir.appendingPathComponent("ServerMedia/\(self.cacheType.subdirectory)", isDirectory: true)
            
            guard let enumerator = FileManager.default.enumerator(
                at: targetDir,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
            ) else {
                return
            }
            
            var imageInfos: [CachedImageInfo] = []
            
            for case let fileURL as URL in enumerator {
                if let resourceValues = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                   let isFile = resourceValues.isRegularFile,
                   isFile,
                   let fileSize = resourceValues.fileSize,
                   let modifiedDate = resourceValues.contentModificationDate {
                    
                    let imageInfo = CachedImageInfo(
                        fileName: fileURL.lastPathComponent,
                        fileURL: fileURL,
                        fileSize: Int64(fileSize),
                        modifiedDate: modifiedDate
                    )
                    imageInfos.append(imageInfo)
                }
            }
            
            // 按修改日期排序（最新的在前）
            imageInfos.sort { $0.modifiedDate > $1.modifiedDate }
            
            DispatchQueue.main.async {
                self.images = imageInfos
            }
        }
    }
}

/// 缓存图片单元格
struct CachedImageCell: View {
    let imageInfo: CachedImageInfo
    @State private var image: UIImage?
    @State private var isLoading = true
    
    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Group {
                    if let image = image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else if isLoading {
                        Rectangle()
                            .fill(Color.gray.opacity(0.2))
                            .overlay(
                                ProgressView()
                            )
                    } else {
                        // 加载失败时显示默认图标
                        Rectangle()
                            .fill(Color.gray.opacity(0.3))
                            .overlay(
                                Image(systemName: imageInfo.isVideo ? "video.fill" : "photo")
                                    .font(.largeTitle)
                                    .foregroundColor(.white)
                            )
                    }
                }
                .frame(width: 100, height: 100)
                .clipped()
                .cornerRadius(8)
                
                // 视频标记
                if imageInfo.isVideo {
                    VStack {
                        Spacer()
                        HStack {
                            Image(systemName: "play.circle.fill")
                                .font(.title2)
                                .foregroundColor(.white)
                                .shadow(radius: 2)
                            Spacer()
                        }
                        .padding(6)
                    }
                    .frame(width: 100, height: 100)
                }
            }
            
            HStack(spacing: 2) {
                if imageInfo.isVideo {
                    Image(systemName: "video.fill")
                        .font(.caption2)
                        .foregroundColor(.orange)
                }
                Text(imageInfo.formattedSize)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .onAppear {
            loadThumbnail()
        }
    }
    
    private func loadThumbnail() {
        DispatchQueue.global(qos: .userInitiated).async {
            var loadedImage: UIImage?
            
            if imageInfo.isVideo {
                // 视频：提取第一帧作为缩略图
                loadedImage = extractVideoThumbnail()
            } else {
                // 图片：直接加载
                if let data = try? Data(contentsOf: imageInfo.fileURL) {
                    loadedImage = UIImage(data: data)
                }
            }
            
            DispatchQueue.main.async {
                self.image = loadedImage
                self.isLoading = false
            }
        }
    }
    
    /// 从视频文件提取缩略图
    private func extractVideoThumbnail() -> UIImage? {
        // 视频缓存是 .dat 文件，需要先复制到临时目录并添加正确扩展名
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("mp4")
        
        defer {
            // 清理临时文件
            try? FileManager.default.removeItem(at: tempURL)
        }
        
        do {
            // 复制视频数据到临时文件
            let data = try Data(contentsOf: imageInfo.fileURL)
            try data.write(to: tempURL)
            
            // 使用 AVAssetImageGenerator 提取缩略图
            let asset = AVAsset(url: tempURL)
            let imageGenerator = AVAssetImageGenerator(asset: asset)
            imageGenerator.appliesPreferredTrackTransform = true // 自动修正方向
            imageGenerator.maximumSize = CGSize(width: 200, height: 200) // 限制尺寸
            
            // 提取第一帧（0秒位置）
            let time = CMTime(seconds: 0, preferredTimescale: 600)
            let cgImage = try imageGenerator.copyCGImage(at: time, actualTime: nil)
            
            return UIImage(cgImage: cgImage)
        } catch {
            print("❌ 提取视频缩略图失败: \(error.localizedDescription)")
            return nil
        }
    }
}

/// 缓存图片详情视图
struct CachedImageDetailView: View {
    let imageInfo: CachedImageInfo
    var onDelete: (() -> Void)?  // 删除回调
    
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var videoURL: URL?
    @State private var showingDeleteAlert = false
    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    
    var body: some View {
        NavigationView {
            VStack {
                // 内容显示区域
                if imageInfo.isVideo {
                    // 视频播放器
                    if let url = videoURL {
                        VideoPlayerView(url: url)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ProgressView("加载视频中...")
                    }
                } else {
                    // 图片显示（带缩放和拖动）
                    if let image = image {
                        GeometryReader { geometry in
                            Image(uiImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: geometry.size.width, height: geometry.size.height)
                                .scaleEffect(scale)
                                .offset(offset)
                                .gesture(
                                    MagnificationGesture()
                                        .onChanged { value in
                                            scale = lastScale * value
                                        }
                                        .onEnded { _ in
                                            lastScale = scale
                                            // 限制缩放范围
                                            if scale < 1 {
                                                withAnimation {
                                                    scale = 1
                                                    lastScale = 1
                                                }
                                            } else if scale > 5 {
                                                withAnimation {
                                                    scale = 5
                                                    lastScale = 5
                                                }
                                            }
                                        }
                                )
                                .gesture(
                                    DragGesture()
                                        .onChanged { value in
                                            offset = CGSize(
                                                width: lastOffset.width + value.translation.width,
                                                height: lastOffset.height + value.translation.height
                                            )
                                        }
                                        .onEnded { _ in
                                            lastOffset = offset
                                        }
                                )
                                .onTapGesture(count: 2) {
                                    // 双击重置
                                    withAnimation {
                                        scale = 1
                                        lastScale = 1
                                        offset = .zero
                                        lastOffset = .zero
                                    }
                                }
                        }
                    } else {
                        ProgressView("加载中...")
                    }
                }
                
                // 文件信息
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("文件名:")
                            .foregroundColor(.secondary)
                        Spacer()
                        Text(imageInfo.fileName)
                            .font(.caption)
                            .lineLimit(1)
                    }
                    
                    HStack {
                        Text("类型:")
                            .foregroundColor(.secondary)
                        Spacer()
                        Text(imageInfo.isVideo ? "视频" : "图片")
                    }
                    
                    HStack {
                        Text("大小:")
                            .foregroundColor(.secondary)
                        Spacer()
                        Text(imageInfo.formattedSize)
                    }
                    
                    HStack {
                        Text("缓存时间:")
                            .foregroundColor(.secondary)
                        Spacer()
                        Text(imageInfo.formattedDate)
                    }
                    
                    if !imageInfo.isVideo {
                        Text("💡 提示：双击图片重置缩放")
                            .font(.caption2)
                            .foregroundColor(.blue)
                    }
                }
                .padding()
                .background(Color(.systemGray6))
                .cornerRadius(8)
                .padding()
            }
            .navigationTitle(imageInfo.isVideo ? "视频详情" : "图片详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") {
                        dismiss()
                    }
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(role: .destructive) {
                        showingDeleteAlert = true
                    } label: {
                        Label("删除", systemImage: "trash")
                            .foregroundColor(.red)
                    }
                }
            }
            .alert("删除缓存文件", isPresented: $showingDeleteAlert) {
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) {
                    deleteMedia()
                }
            } message: {
                Text("确定要删除这个缓存文件吗？")
            }
        }
        .onAppear {
            if imageInfo.isVideo {
                loadVideo()
            } else {
                loadImage()
            }
        }
        .onDisappear {
            // 🔥 重要：视图消失时清理临时视频文件
            cleanupTempVideo()
        }
    }
    
    private func loadImage() {
        DispatchQueue.global(qos: .userInitiated).async {
            if let data = try? Data(contentsOf: imageInfo.fileURL),
               let uiImage = UIImage(data: data) {
                DispatchQueue.main.async {
                    self.image = uiImage
                }
            }
        }
    }
    
    private func loadVideo() {
        DispatchQueue.global(qos: .userInitiated).async {
            // 读取视频数据
            guard let data = try? Data(contentsOf: imageInfo.fileURL) else {
                print("❌ 无法读取视频数据")
                return
            }
            
            // 写入临时文件
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension("mp4")
            
            do {
                try data.write(to: tempURL)
                DispatchQueue.main.async {
                    self.videoURL = tempURL
                    print("✅ 视频加载成功")
                }
            } catch {
                print("❌ 写入临时文件失败: \(error)")
            }
        }
    }
    
    private func cleanupTempVideo() {
        // 清理临时视频文件（如果存在）
        if let url = videoURL {
            try? FileManager.default.removeItem(at: url)
            print("🧹 清理临时视频文件: \(url.lastPathComponent)")
        }
    }
    
    private func deleteMedia() {
        // 删除缓存文件
        try? FileManager.default.removeItem(at: imageInfo.fileURL)
        
        // 清理临时视频文件
        cleanupTempVideo()
        
        // 通知父视图刷新列表
        onDelete?()
        
        dismiss()
    }
}

