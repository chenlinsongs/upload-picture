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
                        onTapCrumb: { breadcrumb in
                            viewModel.navigateTo(path: breadcrumb.path)
                        }
                    )
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .background(Color(.systemGroupedBackground))
                }
                
                // 内容区域
                ScrollView {
                    LazyVStack(spacing: 16, pinnedViews: []) {
                        // 文件夹区域（保留水平 padding）
                        if !viewModel.folders.isEmpty {
                            FolderSectionView(
                                folders: viewModel.folders,
                                onSelectFolder: { folder in
                                    viewModel.enterFolder(folder)
                                }
                            )
                            .padding(.horizontal)
                        }
                        
                        // 文件区域（铺满屏幕宽度，类似系统相册）
                        if !viewModel.files.isEmpty {
                            MediaSectionView(
                                files: viewModel.files,
                                viewModel: viewModel,
                                onSelectFile: { file in
                                    viewModel.previewFile(file)
                                }
                            )
                        }
                        
                        // 空状态
                        if viewModel.folders.isEmpty && viewModel.files.isEmpty && !viewModel.isLoading {
                            EmptyFolderView()
                                .padding(.top, 100)
                        }
                    }
                    .padding(.vertical)
                }
                .refreshable {
                    await viewModel.refresh()
                }
            }
            .navigationTitle(viewModel.selectedRoot?.name ?? "浏览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if viewModel.isAtRoot {
                        Button {
                            viewModel.deselectRoot()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                Text("切换相册")
                            }
                        }
                    } else {
                        Button {
                            viewModel.goBack()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                Text("返回")
                            }
                        }
                    }
                }
            }
            .overlay {
                // 🔥 只在初始加载时显示（files和folders都为空）
                if viewModel.isLoading && viewModel.files.isEmpty && viewModel.folders.isEmpty {
                    ProgressView()
                        .scaleEffect(1.5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.black.opacity(0.1))
                }
            }
        }
        .sheet(item: $viewModel.selectedFile) { _ in
            // 🆕 使用新的容器视图，支持左右滑动切换图片/视频
            MediaPreviewContainerView(
                viewModel: viewModel,
                files: viewModel.files,
                initialIndex: viewModel.selectedFileIndex
            )
        }
    }
}

struct EmptyFolderView: View {
    var body: some View {
        EmptyStateView(
            icon: "photo.on.rectangle.angled",
            message: "此文件夹暂无图片"
        )
    }
}


