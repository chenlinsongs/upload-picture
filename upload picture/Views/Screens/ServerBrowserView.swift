import SwiftUI

struct ServerBrowserView: View {
    @StateObject private var viewModel: ServerBrowserViewModel
    
    init(serverInfo: ServerInfo) {
        let service = ServerMediaService(serverInfo: serverInfo)
        let cache = ServerMediaCache()
        _viewModel = StateObject(
            wrappedValue: ServerBrowserViewModel(
                mediaService: service,
                cacheManager: cache
            )
        )
    }
    
    var body: some View {
        Group {
            if viewModel.selectedRoot == nil {
                RootSelectionView(viewModel: viewModel)
            } else {
                FolderBrowserView(viewModel: viewModel)
            }
        }
        .task {
            await viewModel.loadRoots()
        }
        .alert("错误", isPresented: .constant(viewModel.errorMessage != nil)) {
            Button("确定") {
                viewModel.errorMessage = nil
            }
        } message: {
            if let error = viewModel.errorMessage {
                Text(error)
            }
        }
    }
}




