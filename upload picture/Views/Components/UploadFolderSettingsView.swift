import SwiftUI

/// 上传文件夹设置视图
/// 允许用户选择或创建上传目标文件夹
struct UploadFolderSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var uploadSettings = UploadSettings.shared
    
    /// 服务器地址
    let serverHost: String
    let serverPort: String
    
    @State private var folders: [UploadFolderInfo] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showCreateFolder = false
    @State private var newFolderName = ""
    @State private var isCreating = false
    
    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                if isLoading {
                    ProgressView("加载文件夹列表...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = errorMessage {
                    errorView(error)
                } else {
                    folderListView
                }
            }
            .navigationTitle("上传文件夹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") {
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
                // 🔥 每次视图出现时都强制刷新，确保文件计数是最新的
                loadFolders()
            }
            .onDisappear {
                // 清空缓存，确保下次打开时重新加载
                folders = []
            }
        }
    }
    
    // MARK: - 子视图
    
    private var folderListView: some View {
        List {
            Section {
                ForEach(folders) { folder in
                    folderRow(folder)
                }
            } header: {
                Text("选择上传目标文件夹")
            } footer: {
                Text("所有照片、视频和 Live Photo 都将上传到选择的文件夹中")
            }
        }
        .listStyle(.insetGrouped)
        .refreshable {
            await refreshFolders()
        }
    }
    
    private func folderRow(_ folder: UploadFolderInfo) -> some View {
        Button {
            selectFolder(folder)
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
                
                if isCurrentFolder(folder) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                }
            }
        }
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
    
    private func isCurrentFolder(_ folder: UploadFolderInfo) -> Bool {
        return uploadSettings.uploadFolder == folder.path
    }
    
    private func selectFolder(_ folder: UploadFolderInfo) {
        uploadSettings.setUploadFolder(path: folder.path, name: folder.name)
        dismiss()
    }
    
    private func loadFolders() {
        print("📂 [UploadFolderSettingsView] loadFolders() 被调用")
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
            // 🔥 禁用缓存，确保每次获取最新数据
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
            
            print("📂 [UploadFolderSettingsView] 加载了 \(loadedFolders.count) 个文件夹")
            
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
                
                // 刷新列表并选择新创建的文件夹
                await fetchFolders()
                
                await MainActor.run {
                    // 自动选择新创建的文件夹
                    uploadSettings.setUploadFolder(path: path, name: folderName)
                }
            } else {
                let error = json?["error"] as? String ?? "未知错误"
                print("❌ 创建文件夹失败: \(error)")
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
    UploadFolderSettingsView(serverHost: "192.168.1.100", serverPort: "49153")
}

