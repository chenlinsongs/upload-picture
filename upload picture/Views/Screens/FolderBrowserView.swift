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
                            Task {
                                await viewModel.navigateTo(path: breadcrumb.path)
                            }
                        }
                    )
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .background(Color(.systemGroupedBackground))
                }
                
                // 内容区域
                ScrollView {
                    LazyVStack(spacing: 20, pinnedViews: []) {
                        // 文件夹区域
                        if !viewModel.folders.isEmpty {
                            FolderSectionView(
                                folders: viewModel.folders,
                                onSelectFolder: { folder in
                                    Task {
                                        await viewModel.enterFolder(folder)
                                    }
                                }
                            )
                        }
                        
                        // 文件区域
                        if !viewModel.files.isEmpty {
                            MediaSectionView(
                                files: viewModel.files,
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
                    .padding()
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
                            Task {
                                await viewModel.goBack()
                            }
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
                if viewModel.isLoading {
                    ProgressView()
                        .scaleEffect(1.5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.black.opacity(0.1))
                }
            }
        }
        .sheet(item: $viewModel.selectedFile) { file in
            ImageDetailView(file: file, viewModel: viewModel)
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


