import SwiftUI

/// 上传文件夹选择视图（用于上传流程）
/// 在选择服务器后弹出，让用户选择或创建上传目标文件夹
struct UploadFolderSelectionView: View {
    @Environment(\.dismiss) private var dismiss
    
    /// 服务器地址
    let serverHost: String
    let serverPort: String
    
    /// 选择文件夹后的回调
    let onFolderSelected: (String, String) -> Void  // (path, name)
    
    /// 取消选择的回调
    let onCancel: () -> Void
    
    @State private var folders: [UploadFolderInfo] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showCreateFolder = false
    @State private var newFolderName = ""
    @State private var isCreating = false
    @State private var selectedFolder: UploadFolderInfo?  // 当前选中的文件夹
    
    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                // 提示信息
                HStack {
                    Image(systemName: "info.circle.fill")
                        .foregroundColor(.blue)
                    Text("请选择上传目标文件夹")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .padding()
                .background(Color(.systemGroupedBackground))
                
                if isLoading {
                    Spacer()
                    ProgressView("加载文件夹列表...")
                    Spacer()
                } else if let error = errorMessage {
                    errorView(error)
                } else {
                    folderListView
                }
                
                // 底部确认按钮
                if !isLoading && errorMessage == nil {
                    VStack(spacing: 12) {
                        Divider()
                        
                        if let folder = selectedFolder {
                            Text("已选择: \(folder.name)")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                        
                        Button {
                            confirmSelection()
                        } label: {
                            HStack {
                                Image(systemName: "arrow.up.circle.fill")
                                Text("开始上传")
                            }
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(selectedFolder != nil ? Color.blue : Color.gray.opacity(0.3))
                            .foregroundColor(.white)
                            .cornerRadius(12)
                        }
                        .disabled(selectedFolder == nil)
                        .padding(.horizontal)
                        .padding(.bottom)
                    }
                    .background(Color(.systemBackground))
                }
            }
            .navigationTitle("选择文件夹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") {
                        onCancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showCreateFolder = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                }
            }
            .alert("创建新文件夹", isPresented: $showCreateFolder) {
                TextField("文件夹名称", text: $newFolderName)
                Button("取消", role: .cancel) {
                    newFolderName = ""
                }
                Button("创建") {
                    createFolder()
                }
                .disabled(newFolderName.trimmingCharacters(in: .whitespaces).isEmpty)
            } message: {
                Text("请输入新文件夹的名称")
            }
            .onAppear {
                loadFolders()
            }
        }
    }
    
    // MARK: - 子视图
    
    private var folderListView: some View {
        List {
            ForEach(folders) { folder in
                folderRow(folder)
            }
        }
        .listStyle(.insetGrouped)
        .refreshable {
            await refreshFolders()
        }
    }
    
    private func folderRow(_ folder: UploadFolderInfo) -> some View {
        let isSelected = selectedFolder?.path == folder.path
        
        return Button {
            selectedFolder = folder
        } label: {
            HStack {
                Image(systemName: folder.isRoot ? "house.fill" : "folder.fill")
                    .foregroundColor(folder.isRoot ? .blue : .orange)
                    .frame(width: 24)
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(folder.name)
                        .foregroundColor(.primary)
                    
                    if !folder.isRoot && folder.fileCount > 0 {
                        Text("\(folder.fileCount) 个文件")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                
                Spacer()
                
                // 选中标记
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.blue)
                        .font(.title3)
                } else {
                    Image(systemName: "circle")
                        .foregroundColor(.secondary.opacity(0.5))
                        .font(.title3)
                }
            }
        }
        .listRowBackground(isSelected ? Color.blue.opacity(0.1) : Color.clear)
    }
    
    private func errorView(_ error: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundColor(.orange)
            
            Text("加载失败")
                .font(.headline)
            
            Text(error)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            
            Button("重试") {
                loadFolders()
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    // MARK: - 逻辑方法
    
    private func confirmSelection() {
        guard let folder = selectedFolder else { return }
        print("📂 确认选择文件夹: \(folder.name) (路径: \(folder.path))")
        onFolderSelected(folder.path, folder.name)
        dismiss()
    }
    
    private func loadFolders() {
        print("📂 [UploadFolderSelectionView] loadFolders() 被调用")
        isLoading = true
        errorMessage = nil
        
        Task {
            await fetchFolders()
        }
    }
    
    private func refreshFolders() async {
        await fetchFolders()
    }
    
    private func fetchFolders() async {
        guard !serverHost.isEmpty, !serverPort.isEmpty else {
            await MainActor.run {
                isLoading = false
                errorMessage = "服务器未连接"
            }
            return
        }
        
        let urlString = "http://\(serverHost):\(serverPort)/image/upload/folders"
        guard let url = URL(string: urlString) else {
            await MainActor.run {
                isLoading = false
                errorMessage = "无效的服务器地址"
            }
            return
        }
        
        do {
            // 禁用缓存，确保每次获取最新数据
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            
            let (data, response) = try await URLSession.shared.data(for: request)
            
            guard let httpResponse = response as? HTTPURLResponse,
                  httpResponse.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            
            guard let success = json?["success"] as? Bool, success,
                  let foldersArray = json?["folders"] as? [[String: Any]] else {
                throw NSError(domain: "UploadFolder", code: -1, 
                            userInfo: [NSLocalizedDescriptionKey: "服务器返回格式错误"])
            }
            
            let loadedFolders = foldersArray.compactMap { dict -> UploadFolderInfo? in
                guard let name = dict["name"] as? String,
                      let path = dict["path"] as? String else {
                    return nil
                }
                let isRoot = dict["isRoot"] as? Bool ?? false
                let fileCount = dict["fileCount"] as? Int ?? 0
                print("📂 文件夹: \(name), fileCount: \(fileCount)")
                return UploadFolderInfo(name: name, path: path, isRoot: isRoot, fileCount: fileCount)
            }
            
            print("📂 [UploadFolderSelectionView] 加载了 \(loadedFolders.count) 个文件夹")
            
            await MainActor.run {
                self.folders = loadedFolders
                self.isLoading = false
            }
            
        } catch {
            await MainActor.run {
                self.isLoading = false
                self.errorMessage = error.localizedDescription
            }
        }
    }
    
    private func createFolder() {
        let folderName = newFolderName.trimmingCharacters(in: .whitespaces)
        guard !folderName.isEmpty else { return }
        
        isCreating = true
        
        Task {
            await createFolderOnServer(name: folderName)
            newFolderName = ""
        }
    }
    
    private func createFolderOnServer(name: String) async {
        guard !serverHost.isEmpty, !serverPort.isEmpty else {
            return
        }
        
        let urlString = "http://\(serverHost):\(serverPort)/image/upload/folders/create?name=\(name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? name)"
        guard let url = URL(string: urlString) else {
            return
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            
            guard let httpResponse = response as? HTTPURLResponse,
                  httpResponse.statusCode == 200 else {
                print("❌ 创建文件夹失败: 服务器错误")
                return
            }
            
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            
            if let success = json?["success"] as? Bool, success,
               let path = json?["path"] as? String,
               let folderName = json?["name"] as? String {
                print("✅ 文件夹创建成功: \(folderName)")
                
                // 刷新列表并自动选中新创建的文件夹
                await fetchFolders()
                await MainActor.run {
                    // 选中新创建的文件夹
                    selectedFolder = UploadFolderInfo(name: folderName, path: path, isRoot: false, fileCount: 0)
                }
            } else {
                let error = json?["error"] as? String ?? "未知错误"
                print("❌ 创建文件夹失败: \(error)")
                // 刷新列表
                await fetchFolders()
            }
            
        } catch {
            print("❌ 创建文件夹请求失败: \(error)")
        }
        
        await MainActor.run {
            isCreating = false
        }
    }
}

#Preview {
    UploadFolderSelectionView(
        serverHost: "192.168.1.100",
        serverPort: "50000",
        onFolderSelected: { path, name in
            print("Selected: \(name) at \(path)")
        },
        onCancel: {
            print("Cancelled")
        }
    )
}

