import SwiftUI

struct RootSelectionView: View {
    @ObservedObject var viewModel: ServerBrowserViewModel
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if viewModel.isLoadingRoots {
                        ProgressView("加载相册库...")
                            .padding()
                    } else if viewModel.mediaRoots.isEmpty {
                        EmptyStateView(
                            icon: "folder.badge.questionmark",
                            message: "服务器未配置相册目录"
                        )
                    } else {
                        ForEach(viewModel.mediaRoots) { root in
                            RootCard(root: root)
                                .onTapGesture {
                                    Task {
                                        await viewModel.selectRoot(root)
                                    }
                                }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("选择相册库")
            .navigationBarTitleDisplayMode(.inline)  // 🔥 使用 inline 模式，标题居中显示
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task {
                            await viewModel.refreshRoots()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(viewModel.isLoadingRoots)
                }
            }
        }
    }
}

struct EmptyStateView: View {
    let icon: String
    let message: String
    
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: icon)
                .font(.system(size: 60))
                .foregroundColor(.gray)
            
            Text(message)
                .font(.headline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
    }
}


