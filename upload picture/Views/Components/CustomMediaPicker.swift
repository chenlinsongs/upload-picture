import SwiftUI
import Photos
import PhotosUI

struct CustomMediaPicker: View {
    @Environment(\.dismiss) private var dismiss
    var onConfirm: ([PHAsset]) -> Void
    
    @State private var allAssets: [PHAsset] = []
    @State private var selectedAssets: Set<String> = []
    @State private var isLoading = false
    @State private var thumbnails: [String: UIImage] = [:]
    @State private var showLimitedAccessAlert = false
    
    private let imageManager = PHCachingImageManager()
    private let thumbnailSize = CGSize(width: 200, height: 200)
    
    var body: some View {
        NavigationView {
            VStack(spacing: 0) {

                // ⚠️ 有限访问权限警告横幅
                if PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("照片访问权限受限")
                                .font(.caption)
                                .fontWeight(.semibold)
                            Text("只能访问部分照片，点击查看如何开启完整访问")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 12)
                    .background(Color.orange.opacity(0.15))
                    .onTapGesture {
                        showLimitedAccessAlert = true
                    }
                }
                
                // 顶部统计信息
                if !isLoading && !allAssets.isEmpty {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("相册共 \(allAssets.count) 个媒体")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            if selectedAssets.count > 0 {
                                Text("已选择 \(selectedAssets.count) 个")
                                    .font(.caption)
                                    .foregroundColor(.blue)
                                    .fontWeight(.semibold)
                            }
                        }
                        Spacer()
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .background(Color(.systemBackground))
                    Divider()
                }
                
                // 主内容区域
                if isLoading {
                    VStack(spacing: 16) {
                        ProgressView()
                            .scaleEffect(1.2)
                        Text("加载媒体资源...")
                            .font(.headline)
                            .foregroundColor(.secondary)
                        Text("这可能需要一些时间...")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if allAssets.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 60))
                            .foregroundColor(.gray)
                        Text("相册中没有媒体")
                            .font(.headline)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    mediaGridView
                }
            }
            .navigationTitle("选择媒体")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") {
                        dismiss()
                    }
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        Button(selectedAssets.count == allAssets.count ? "取消全选" : "全选") {
                            toggleSelectAll()
                        }
                        .disabled(allAssets.isEmpty)
                        
                        Button("完成") {
                            confirmSelection()
                        }
                        .disabled(selectedAssets.isEmpty)
                        .fontWeight(.semibold)
                    }
                }
            }
        }
        .onAppear {
            loadAllAssets()
        }
        .alert("照片访问权限受限", isPresented: $showLimitedAccessAlert) {
            Button("去设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("当前仅能访问 \(allAssets.count) 张照片。\n\n要访问所有照片，请：\n1. 打开「设置」>「隐私与安全性」>「照片」\n2. 找到本应用\n3. 选择「完全访问」或「所有照片」")
        }
    }
    
    private var mediaGridView: some View {
        ScrollView {
            LazyVGrid(columns: [
                GridItem(.flexible(), spacing: 2),
                GridItem(.flexible(), spacing: 2),
                GridItem(.flexible(), spacing: 2)
            ], spacing: 2) {
                ForEach(allAssets, id: \.localIdentifier) { asset in
                    MediaGridCell(
                        asset: asset,
                        thumbnail: thumbnails[asset.localIdentifier],
                        isSelected: selectedAssets.contains(asset.localIdentifier)
                    ) {
                        toggleSelection(for: asset)
                    }
                }
            }
        }
    }
    
    private func loadAllAssets() {
        isLoading = true
        
        Task {
            // 检查并请求完整照片库访问权限
            let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            print("📸 当前照片权限状态: \(status.rawValue)")
            
            if status == .limited {
                print("⚠️ 当前仅有「有限照片访问」权限，只能访问部分照片")
                // 提示用户修改权限
                await MainActor.run {
                    self.showLimitedAccessAlert = true
                }
            } else if status != .authorized {
                print("🔐 请求照片库完整访问权限...")
                let newStatus = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                if newStatus == .limited {
                    print("⚠️ 用户选择了「有限照片访问」，只能访问选中的照片")
                } else if newStatus != .authorized {
                    print("❌ 未获得照片访问权限")
                    await MainActor.run {
                        self.isLoading = false
                    }
                    return
                }
            }
            
            let fetchOptions = PHFetchOptions()
            fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            
            // 🔑 包含 iCloud 照片（非常重要！）
            fetchOptions.includeHiddenAssets = true  // ✅ 包含隐藏照片
            fetchOptions.includeAllBurstAssets = true  // ✅ 包含连拍照片
            // 注意：默认会包含 iCloud 照片，但可能需要等待同步
            
            // 🔍 调试：检查不同类型的资源数量
            let allPhotos = PHAsset.fetchAssets(with: .image, options: fetchOptions)
            let allVideos = PHAsset.fetchAssets(with: .video, options: fetchOptions)
            
            // 🔑 方法1: 直接获取所有媒体（默认方式）
            let defaultAssets = PHAsset.fetchAssets(with: fetchOptions)
            
            // 🔑 方法2: 尝试从"所有照片"智能相册获取（可能包含更多）
            var allAssets = defaultAssets
            
            // 📊 收集所有相册信息（用于调试和后续处理）
            let userAlbums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
            let smartAlbums = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .any, options: nil)
            
            // 尝试从"所有照片"智能相册获取
            let allPhotosAlbums = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumUserLibrary, options: nil)
            if let allPhotosAlbum = allPhotosAlbums.firstObject {
                let assetsFromAllPhotos = PHAsset.fetchAssets(in: allPhotosAlbum, options: fetchOptions)
                print("📌 从「所有照片」智能相册: \(assetsFromAllPhotos.count) 个")
                if assetsFromAllPhotos.count > defaultAssets.count {
                    allAssets = assetsFromAllPhotos
                    print("✅ 使用「所有照片」相册（数量更多）")
                }
            }
            
            // 🔥 额外检查：获取所有类型的资源
            let allAudio = PHAsset.fetchAssets(with: .audio, options: fetchOptions)
            
            // 🔥 检查不包含隐藏和连拍的数量（用于对比）
            let basicOptions = PHFetchOptions()
            basicOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let basicAssets = PHAsset.fetchAssets(with: basicOptions)
            
            // 🔥 统计连拍照片
            var burstCount = 0
            var burstRepresentativeCount = 0
            allAssets.enumerateObjects { asset, _, _ in
                if asset.representsBurst {
                    burstRepresentativeCount += 1
                }
                if asset.burstIdentifier != nil {
                    burstCount += 1
                }
            }
            
            print("🔍 照片库详细统计：")
            print("   📷 照片数量: \(allPhotos.count)")
            print("   🎬 视频数量: \(allVideos.count)")
            print("   🎵 音频数量: \(allAudio.count)")
            print("   📊 总媒体数: \(allAssets.count)")
            print("   📸 基础获取(无隐藏/连拍): \(basicAssets.count) 个")
            print("   🔄 连拍照片: \(burstCount) 个 (代表: \(burstRepresentativeCount) 个)")
            print("   ➕ 因包含连拍/隐藏增加: \(allAssets.count - basicAssets.count) 个")
            
            // 🔥 检查系统相册计数
            print("\n📱 系统智能相册详细：")
            let allSmartAlbumTypes: [(PHAssetCollectionSubtype, String)] = [
                (.smartAlbumUserLibrary, "所有照片"),
                (.smartAlbumFavorites, "收藏"),
                (.smartAlbumRecentlyAdded, "最近添加"),
                (.smartAlbumVideos, "视频"),
                (.smartAlbumSelfPortraits, "自拍"),
                (.smartAlbumScreenshots, "截屏"),
                (.smartAlbumLivePhotos, "Live Photos"),
                (.smartAlbumPanoramas, "全景照片"),
                (.smartAlbumSlomoVideos, "慢动作"),
                (.smartAlbumTimelapses, "延时摄影"),
                (.smartAlbumBursts, "连拍快照"),
                (.smartAlbumAllHidden, "已隐藏"),
                (.smartAlbumAnimated, "动图"),
                (.smartAlbumLongExposures, "长曝光"),
                (.smartAlbumRAW, "RAW"),
                (.smartAlbumCinematic, "电影效果"),
            ]
            
            for (subtype, name) in allSmartAlbumTypes {
                let albums = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: subtype, options: nil)
                if let album = albums.firstObject {
                    let count = PHAsset.fetchAssets(in: album, options: nil).count
                    if count > 0 {
                        print("   - \(name): \(count)")
                    }
                }
            }
            
            // 🔥 iCloud 共享相册
            print("\n☁️ iCloud 共享相册：")
            let sharedAlbums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumCloudShared, options: nil)
            var totalShared = 0
            sharedAlbums.enumerateObjects { collection, _, _ in
                let count = PHAsset.fetchAssets(in: collection, options: nil).count
                if count > 0 {
                    print("   - \(collection.localizedTitle ?? "未命名"): \(count)")
                    totalShared += count
                }
            }
            print("   共享相册总计: \(totalShared) 个")
            
            print("\n📈 差异分析：")
            print("   代码获取: \(allAssets.count) 个")
            print("   共享相册: \(totalShared) 个（可能不在主库中）")
            print("   ⚠️ 注意: 最近删除的照片无法通过 API 访问，可能是差异来源")
            
            // 🔍 检查所有相册
            
            print("\n📁 相册列表：")
            print("📂 用户相册（\(userAlbums.count) 个）：")
            userAlbums.enumerateObjects { collection, _, _ in
                let count = PHAsset.fetchAssets(in: collection, options: nil).count
                if count > 0 {
                    print("   - \(collection.localizedTitle ?? "未命名"): \(count) 个项目")
                }
            }
            
            print("\n🔖 智能相册：")
            smartAlbums.enumerateObjects { collection, _, _ in
                let count = PHAsset.fetchAssets(in: collection, options: nil).count
                if count > 0 {
                    print("   - \(collection.localizedTitle ?? "未命名"): \(count) 个项目")
                }
            }
            
            
            // 🔑 方法3: 终极方案 - 如果以上方法仍不够，合并所有相册的照片
            if allAssets.count < 1200 {  // 如果少于1200，可能遗漏了照片
                print("⚠️ 检测到可能的遗漏，尝试从所有相册收集...")
                var allAssetIdentifiers = Set<String>()
                var totalCountBeforeDedup = 0
                
                // 收集所有智能相册的资源
                var smartAlbumCount = 0
                smartAlbums.enumerateObjects { collection, _, _ in
                    let assets = PHAsset.fetchAssets(in: collection, options: nil)
                    smartAlbumCount += assets.count
                    assets.enumerateObjects { asset, _, _ in
                        allAssetIdentifiers.insert(asset.localIdentifier)
                    }
                }
                totalCountBeforeDedup += smartAlbumCount
                print("   📱 智能相册: \(smartAlbumCount) 个项目（未去重）")
                
                // 收集所有用户相册的资源
                var userAlbumCount = 0
                userAlbums.enumerateObjects { collection, _, _ in
                    let assets = PHAsset.fetchAssets(in: collection, options: nil)
                    userAlbumCount += assets.count
                    assets.enumerateObjects { asset, _, _ in
                        allAssetIdentifiers.insert(asset.localIdentifier)
                    }
                }
                totalCountBeforeDedup += userAlbumCount
                print("   👤 用户相册: \(userAlbumCount) 个项目（未去重）")
                
                // 收集 iCloud 共享相册的资源
                var sharedAlbumCount = 0
                let sharedAlbums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumCloudShared, options: nil)
                sharedAlbums.enumerateObjects { collection, _, _ in
                    let assets = PHAsset.fetchAssets(in: collection, options: nil)
                    sharedAlbumCount += assets.count
                    assets.enumerateObjects { asset, _, _ in
                        allAssetIdentifiers.insert(asset.localIdentifier)
                    }
                }
                totalCountBeforeDedup += sharedAlbumCount
                print("   ☁️ 共享相册: \(sharedAlbumCount) 个项目（未去重）")
                
                // 收集隐藏相册的资源
                var hiddenAlbumCount = 0
                let hiddenAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumAllHidden, options: nil)
                if let hidden = hiddenAlbum.firstObject {
                    let assets = PHAsset.fetchAssets(in: hidden, options: nil)
                    hiddenAlbumCount = assets.count
                    assets.enumerateObjects { asset, _, _ in
                        allAssetIdentifiers.insert(asset.localIdentifier)
                    }
                }
                totalCountBeforeDedup += hiddenAlbumCount
                print("   🔒 隐藏相册: \(hiddenAlbumCount) 个项目（未去重）")
                
                print("\n📊 统计结果：")
                print("   - 去重前总数: \(totalCountBeforeDedup) 个项目")
                print("   - 去重后总数: \(allAssetIdentifiers.count) 个资源")
                print("   - 重复项数量: \(totalCountBeforeDedup - allAssetIdentifiers.count) 个")
                
                // 如果合并后的数量更多，使用合并结果
                if allAssetIdentifiers.count > allAssets.count {
                    print("✅ 使用合并方案（发现了 \(allAssetIdentifiers.count - allAssets.count) 个额外资源）")
                    let fetchResult = PHAsset.fetchAssets(
                        withLocalIdentifiers: Array(allAssetIdentifiers), 
                        options: fetchOptions
                    )
                    allAssets = fetchResult
                }
            }
            
            let fetchResult = allAssets
            var assets: [PHAsset] = []
            
            fetchResult.enumerateObjects { asset, _, _ in
                assets.append(asset)
            }
            
            // 🔥 按创建时间倒序排序（最新的在前面）
            assets.sort { asset1, asset2 in
                let date1 = asset1.creationDate ?? Date.distantPast
                let date2 = asset2.creationDate ?? Date.distantPast
                return date1 > date2  // 倒序：新的在前
            }
            
            await MainActor.run {
                self.allAssets = assets
                print("📸 相册加载完成：共 \(assets.count) 个媒体资源（按时间倒序排列）")
                self.isLoading = false
            }
            
            // 批量预加载缩略图
            await loadThumbnails(for: assets)
        }
    }
    
    private func loadThumbnails(for assets: [PHAsset]) async {
        let options = PHImageRequestOptions()
        options.deliveryMode = .fastFormat  // 使用 fastFormat 避免多次回调
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false
        
        // 批量预加载前面的资源
        imageManager.startCachingImages(
            for: Array(assets.prefix(100)),
            targetSize: thumbnailSize,
            contentMode: .aspectFill,
            options: options
        )
        
        // 分批并发加载缩略图（每批30个）
        let batchSize = 30
        for batchStart in stride(from: 0, to: assets.count, by: batchSize) {
            let batchEnd = min(batchStart + batchSize, assets.count)
            let batch = Array(assets[batchStart..<batchEnd])
            
            // 并发加载当前批次
            await withTaskGroup(of: Void.self) { group in
                for asset in batch {
                    group.addTask {
                        await self.loadThumbnail(for: asset)
                    }
                }
            }
        }
    }
    
    private func loadThumbnail(for asset: PHAsset) async {
        let options = PHImageRequestOptions()
        options.deliveryMode = .fastFormat  // 使用 fastFormat 只返回一次
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false
        
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            imageManager.requestImage(
                for: asset,
                targetSize: thumbnailSize,
                contentMode: .aspectFill,
                options: options
            ) { image, _ in
                if let image = image {
                    Task { @MainActor in
                        self.thumbnails[asset.localIdentifier] = image
                    }
                }
                // fastFormat 模式下只会调用一次回调
                continuation.resume()
            }
        }
    }
    
    private func toggleSelection(for asset: PHAsset) {
        if selectedAssets.contains(asset.localIdentifier) {
            selectedAssets.remove(asset.localIdentifier)
        } else {
            selectedAssets.insert(asset.localIdentifier)
        }
    }
    
    private func toggleSelectAll() {
        if selectedAssets.count == allAssets.count {
            // 取消全选
            selectedAssets.removeAll()
        } else {
            // 全选
            selectedAssets = Set(allAssets.map { $0.localIdentifier })
        }
    }
    
    private func confirmSelection() {
        let selectedAssetsList = allAssets.filter { selectedAssets.contains($0.localIdentifier) }
        onConfirm(selectedAssetsList)
        dismiss()
    }
}

