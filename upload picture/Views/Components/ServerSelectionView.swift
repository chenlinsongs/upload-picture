import SwiftUI
import Combine

struct ServerSelectionView: View {
    @ObservedObject var serverDiscovery: ServerDiscoveryManager
    @Binding var selectedServer: ServerInfo?
    @Binding var serverHost: String
    @Binding var serverPort: String
    @Binding var isPresented: Bool
    @Binding var shouldStartUpload: Bool
    @Binding var showToast: Bool
    @Binding var toastMessage: String
    
    // 🆕 模式控制：是否触发上传（false=仅浏览）
    var triggerUpload: Bool = true

    @State private var showManualInput: Bool = false
    @State private var manualIP: String = ""
    @State private var manualPort: String = "50000"
    @State private var testResult: String = ""
    @State private var isTesting: Bool = false
    @State private var showConfirmButton: Bool = false
    
    // 🔥 用于跟踪当前聚焦的输入框，支持粘贴功能
    enum InputField {
        case ip, port
    }
    @FocusState private var focusedField: InputField?
    
    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                ScrollView {
                VStack(spacing: 20) {
                    // 扫描控制区域
                    if !serverDiscovery.isScanning {
                        VStack(spacing: 16) {
                            // 扫描按钮
                            Button(action: {
                                hideKeyboard()
                                serverDiscovery.startScanning(mode: .full, currentServerHost: serverHost)
                            }) {
                                HStack {
                                    Image(systemName: "magnifyingglass")
                                    Text("搜寻服务器")
                                }
                                .font(.headline)
                                .foregroundColor(.white)
                                .padding()
                                .frame(maxWidth: .infinity)
                                .background(Color.blue)
                                .cornerRadius(12)
                            }
                            .padding(.horizontal, 24)
                            
                            // 提示信息
                            Text("在当前局域网内搜寻可用的服务器")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 24)
                        }
                        .padding(.top, 16)
                    }
                    
                    // 扫描进度或服务器列表
                    if serverDiscovery.isScanning {
                        // 扫描进行中
                        VStack(spacing: 20) {
                            if serverDiscovery.discoveredServers.isEmpty {
                                // 还没有发现服务器，显示大的进度条
                                CircularProgressView(
                                    progress: Double(serverDiscovery.scannedIPCount) / max(Double(serverDiscovery.totalIPCount), 1.0),
                                    scannedCount: serverDiscovery.scannedIPCount,
                                    totalCount: serverDiscovery.totalIPCount
                                )
                                .padding(.top, 40)
                                
                                Text(serverDiscovery.scanProgress)
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                            } else {
                                // 已发现服务器，显示标题和小进度条
                                VStack(spacing: 12) {
                                    HStack(spacing: 12) {
                                        Text("已发现 \(serverDiscovery.discoveredServers.count) 个服务器")
                                            .font(.headline)
                                        ProgressView()
                                            .scaleEffect(0.8)
                                    }
                                    
                                    Text("继续扫描中...")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                    
                                    // 小的进度条
                                    CircularProgressView(
                                        progress: Double(serverDiscovery.scannedIPCount) / max(Double(serverDiscovery.totalIPCount), 1.0),
                                        scannedCount: serverDiscovery.scannedIPCount,
                                        totalCount: serverDiscovery.totalIPCount
                                    )
                                    .scaleEffect(0.6)
                                    .frame(height: 100)
                                }
                                .padding(.bottom, 10)
                                
                                // 服务器网格
                                serverGridView
                            }
                        }
                    } else if !serverDiscovery.discoveredServers.isEmpty {
                        // 扫描完成且有服务器
                        VStack(spacing: 16) {
                            Text("发现 \(serverDiscovery.discoveredServers.count) 个服务器")
                                .font(.headline)
                                .padding(.top, 8)
                            
                            serverGridView
                        }
                    } else if serverDiscovery.scanCompleted {
                        // 扫描完成但未发现服务器
                        VStack(spacing: 24) {
                            Image(systemName: "server.rack")
                                .font(.system(size: 60))
                                .foregroundColor(.gray)
                            Text("未发现可用服务器")
                                .font(.headline)
                                .foregroundColor(.secondary)
                        }
                        .padding(.top, 60)
                    }
                    
                    // 手动输入区域（只在扫描完成且未发现服务器时显示）
                    if serverDiscovery.scanCompleted && serverDiscovery.discoveredServers.isEmpty {
                        Divider()
                            .padding(.horizontal, 24)
                            .padding(.vertical, 8)
                        
                        VStack(spacing: 16) {
                            Text("手动输入服务器")
                                .font(.headline)
                            
                            // IP和端口输入
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("IP地址")
                                        .font(.subheadline)
                                        .foregroundColor(.secondary)
                                    TextField("192.168.1.100", text: $manualIP)
                                        .font(.body)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 14)
                                        .background(Color(.systemGray6))
                                        .cornerRadius(10)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10)
                                                .stroke(Color(.systemGray4), lineWidth: 1)
                                        )
                                        .keyboardType(.decimalPad)
                                        .focused($focusedField, equals: .ip)
                                }
                                
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("端口")
                                        .font(.subheadline)
                                        .foregroundColor(.secondary)
                                    TextField("50000", text: $manualPort)
                                        .font(.body)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 14)
                                        .background(Color(.systemGray6))
                                        .cornerRadius(10)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10)
                                                .stroke(Color(.systemGray4), lineWidth: 1)
                                        )
                                        .keyboardType(.numberPad)
                                        .focused($focusedField, equals: .port)
                                        .frame(width: 100)
                                }
                            }
                            .toolbar {
                                ToolbarItemGroup(placement: .keyboard) {
                                    // 🔥 粘贴按钮
                                    Button {
                                        pasteFromClipboard()
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "doc.on.clipboard")
                                            Text("粘贴")
                                        }
                                    }
                                    
                                    Spacer()
                                    
                                    Button("完成") {
                                        hideKeyboard()
                                    }
                                }
                            }
                            .padding(.horizontal, 24)
                            
                            // 测试连接按钮
                            Button(action: {
                                hideKeyboard()
                                testConnection()
                            }) {
                                HStack(spacing: 10) {
                                    if isTesting {
                                        ProgressView()
                                            .progressViewStyle(CircularProgressViewStyle(tint: .white))
                                            .scaleEffect(0.9)
                                    } else {
                                        Image(systemName: "antenna.radiowaves.left.and.right")
                                            .font(.system(size: 16, weight: .semibold))
                                    }
                                    Text(isTesting ? "正在测试..." : "测试连接")
                                        .font(.system(size: 16, weight: .semibold))
                                }
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .background(
                                    LinearGradient(
                                        colors: isTesting 
                                            ? [Color.gray, Color.gray.opacity(0.8)]
                                            : [Color.orange, Color.orange.opacity(0.85)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .cornerRadius(12)
                                .shadow(color: isTesting ? .clear : Color.orange.opacity(0.3), radius: 8, x: 0, y: 4)
                            }
                            .disabled(isTesting)
                            .padding(.horizontal, 24)
                            .padding(.top, 8)
                            
                            // 测试结果
                            if !testResult.isEmpty {
                                HStack(spacing: 8) {
                                    Image(systemName: testResult.contains("成功") ? "checkmark.circle.fill" : "xmark.circle.fill")
                                        .foregroundColor(testResult.contains("成功") ? .green : .red)
                                    Text(testResult)
                                        .font(.subheadline)
                                        .foregroundColor(.primary)
                                        .multilineTextAlignment(.leading)
                                }
                                .padding()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(testResult.contains("成功") 
                                            ? Color.green.opacity(0.1) 
                                            : Color.red.opacity(0.1))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(testResult.contains("成功") 
                                            ? Color.green.opacity(0.3) 
                                            : Color.red.opacity(0.3), lineWidth: 1)
                                )
                                .padding(.horizontal, 24)
                            }
                            
                            // 确认按钮（测试成功后显示）
                            if showConfirmButton {
                                Button(action: {
                                    confirmAndClose()
                                }) {
                                    HStack(spacing: 10) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 18, weight: .semibold))
                                        Text("使用该服务器")
                                            .font(.system(size: 17, weight: .semibold))
                                    }
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 16)
                                    .background(
                                        LinearGradient(
                                            colors: [Color.green, Color.green.opacity(0.85)],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .cornerRadius(12)
                                    .shadow(color: Color.green.opacity(0.3), radius: 8, x: 0, y: 4)
                                }
                                .padding(.horizontal, 24)
                            }
                        }
                        .padding(.vertical, 16)
                    }
                    
                    Spacer(minLength: 40)
                }
            }

            }
            .navigationTitle("选择服务器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if serverDiscovery.isScanning {
                        Button("停止") {
                            serverDiscovery.stopScanning()
                        }
                        .foregroundColor(.red)
                    }
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") {
                        // 关闭页面前先停止扫描
                        if serverDiscovery.isScanning {
                            serverDiscovery.stopScanning()
                        }
                        isPresented = false
                    }
                }
            }
            .onAppear {
                // 重置扫描状态，避免显示上次扫描的结果
                serverDiscovery.scanCompleted = false
                // 清除之前选中的服务器，要求用户重新选择
                selectedServer = nil
                serverDiscovery.triggerLocalNetworkPermission()
            }
        }
    }
    
    // 服务器网格视图 - 居中显示
    private var serverGridView: some View {
        Group {
            if serverDiscovery.discoveredServers.count <= 2 {
                // 🔥 1-2个服务器时，使用 HStack 居中显示
                HStack(spacing: 20) {
                    ForEach(serverDiscovery.discoveredServers) { server in
                        AirDropServerCard(
                            server: server,
                            isSelected: selectedServer?.id == server.id && selectedServer?.port == server.port,
                            action: {
                                selectServer(server)
                            }
                        )
                        .frame(width: 150)
                    }
                }
                .frame(maxWidth: .infinity)  // 让 HStack 占满宽度，内容自动居中
            } else {
                // 🔥 3个或更多服务器时，使用网格布局
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 20),
                        GridItem(.flexible(), spacing: 20)
                    ],
                    spacing: 20
                ) {
                    ForEach(serverDiscovery.discoveredServers) { server in
                        AirDropServerCard(
                            server: server,
                            isSelected: selectedServer?.id == server.id && selectedServer?.port == server.port,
                            action: {
                                selectServer(server)
                            }
                        )
                    }
                }
                .padding(.horizontal, 24)
            }
        }
    }
    
    // 选择服务器并立即开始上传
    private func selectServer(_ server: ServerInfo) {
        // 震动反馈
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        
        // 选中服务器
        selectedServer = server
        serverHost = server.ipAddress
        serverPort = server.port
        print("✅ 已选择服务器: \(server.displayName) (用户: \(server.userName))")
        
        // 如果扫描还在进行，停止扫描
        if serverDiscovery.isScanning {
            serverDiscovery.stopScanning()
            print("⏸️ 已自动停止扫描")
        }
        
        // 根据模式决定下一步
        if triggerUpload {
            shouldStartUpload = true  // 触发下一步（文件夹选择）
            // 🔥 不在这里显示 toast，等文件夹选择完成后再显示
            print("🚀 服务器选择完成，进入文件夹选择")
        } else {
            toastMessage = "已连接到 \(server.userName)"
            showToast = true  // 🔥 只在浏览模式下显示 toast
            print("🌐 浏览模式：仅选择服务器，不触发上传")
        }
        
        isPresented = false
    }
    
    // 🔥 从剪贴板粘贴
    private func pasteFromClipboard() {
        guard let pasteString = UIPasteboard.general.string else { return }
        
        let trimmed = pasteString.trimmingCharacters(in: .whitespacesAndNewlines)
        
        switch focusedField {
        case .ip:
            // 智能解析：如果粘贴的是 IP:Port 格式，自动分离
            if trimmed.contains(":") {
                let parts = trimmed.split(separator: ":")
                if parts.count == 2 {
                    manualIP = String(parts[0])
                    manualPort = String(parts[1])
                    return
                }
            }
            // 普通粘贴
            manualIP = trimmed
            
        case .port:
            // 只保留数字
            manualPort = trimmed.filter { $0.isNumber }
            
        case .none:
            break
        }
    }
    
    // 测试连接
    private func testConnection() {
        guard !manualIP.isEmpty, !manualPort.isEmpty else {
            testResult = "❌ 请输入IP和端口"
            return
        }
        
        guard let _ = Int(manualPort) else {
            testResult = "❌ 端口格式无效"
            return
        }
        
        isTesting = true
        testResult = ""
        showConfirmButton = false
        
        // 更新serverHost和serverPort以便测试
        serverHost = manualIP
        serverPort = manualPort
        
        Task {
            print("🔗 开始测试连接: \(manualIP):\(manualPort)")
            
            guard let portInt = Int(manualPort) else {
                await MainActor.run {
                    testResult = "❌ 端口格式无效"
                    isTesting = false
                }
                return
            }
            
            if let serverInfo = await serverDiscovery.checkServer(ip: manualIP, port: portInt) {
                await MainActor.run {
                    testResult = "✅ 连接成功！\n服务器: \(manualIP):\(manualPort)\n用户: \(serverInfo.userName)"
                    isTesting = false
                    showConfirmButton = true
                    
                    // 🔥 保存服务器信息，使用用户输入的 IP 而不是服务器返回的 IP
                    // 这对于 VPN 场景很重要：用户输入 VPN IP，但服务器返回的是内网 IP
                    var manualServerInfo = serverInfo
                    manualServerInfo.ipAddress = manualIP  // 🔥 使用用户输入的 IP
                    manualServerInfo.port = manualPort
                    selectedServer = manualServerInfo
                    
                    print("✅ 测试成功，显示确认按钮")
                    print("📡 使用用户输入的 IP: \(manualIP):\(manualPort)")
                }
            } else {
                await MainActor.run {
                    testResult = "❌ 无法连接到 \(manualIP):\(manualPort)\n请检查IP、端口和网络连接"
                    isTesting = false
                    showConfirmButton = false
                    print("❌ 测试失败")
                }
            }
        }
    }
    
    // 确认并关闭
    private func confirmAndClose() {
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        
        print("✅ 确认使用服务器: \(manualIP):\(manualPort)")
        print("📡 最终配置: serverHost=\(serverHost), serverPort=\(serverPort)")
        
        // 关闭页面前先停止扫描
        if serverDiscovery.isScanning {
            serverDiscovery.stopScanning()
        }
        
        // 获取服务器显示名称（优先使用用户名，否则使用 IP）
        let serverDisplayName = selectedServer?.userName ?? manualIP
        
        // 根据模式决定下一步
        if triggerUpload {
            shouldStartUpload = true  // 触发下一步（文件夹选择）
            // 🔥 不在这里显示 toast，等文件夹选择完成后再显示
            print("🚀 手动配置服务器完成，进入文件夹选择")
        } else {
            toastMessage = "已连接到 \(serverDisplayName)"
            showToast = true  // 🔥 只在浏览模式下显示 toast
            print("🌐 浏览模式：手动配置服务器，不触发上传")
        }
        
        isPresented = false
    }
}
