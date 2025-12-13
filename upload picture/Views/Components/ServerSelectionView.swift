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
    @State private var manualPort: String = "49153"
    @State private var testResult: String = ""
    @State private var isTesting: Bool = false
    @State private var showConfirmButton: Bool = false
    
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
                                    Image(systemName: "arrow.clockwise")
                                    Text("扫描整个子网")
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
                            Text("根据子网掩码扫描整个子网内的所有设备")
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
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("IP地址")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                    TextField("192.168.1.100", text: $manualIP)
                                        .textFieldStyle(RoundedBorderTextFieldStyle())
                                        .keyboardType(.decimalPad)
                                }
                                
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("端口")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                    TextField("49153", text: $manualPort)
                                        .textFieldStyle(RoundedBorderTextFieldStyle())
                                        .keyboardType(.numberPad)
                                        .frame(width: 80)
                                }
                            }
                            .toolbar {
                                ToolbarItemGroup(placement: .keyboard) {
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
                                HStack {
                                    if isTesting {
                                        ProgressView()
                                            .scaleEffect(0.8)
                                    } else {
                                        Image(systemName: "link")
                                    }
                                    Text(isTesting ? "测试中..." : "测试连接")
                                }
                                .font(.subheadline)
                                .foregroundColor(.white)
                                .padding(.vertical, 12)
                                .padding(.horizontal, 24)
                                .background(isTesting ? Color.gray : Color.orange)
                                .cornerRadius(10)
                            }
                            .disabled(isTesting)
                            
                            // 测试结果
                            if !testResult.isEmpty {
                                Text(testResult)
                                    .font(.subheadline)
                                    .foregroundColor(testResult.contains("成功") ? .green : .red)
                                    .padding(.horizontal, 24)
                            }
                            
                            // 确认按钮（测试成功后显示）
                            if showConfirmButton {
                                Button(action: {
                                    confirmAndClose()
                                }) {
                                    HStack {
                                        Image(systemName: "checkmark.circle.fill")
                                        Text("使用该服务器")
                                    }
                                    .font(.headline)
                                    .foregroundColor(.white)
                                    .padding()
                                    .frame(maxWidth: .infinity)
                                    .background(Color.green)
                                    .cornerRadius(12)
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
    
    // 服务器网格视图
    private var serverGridView: some View {
        LazyVGrid(
            columns: [
                GridItem(.adaptive(minimum: 140, maximum: 160), spacing: 20)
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
        
        // 根据模式决定是否触发上传
        if triggerUpload {
            shouldStartUpload = true
            toastMessage = "开始上传到 \(server.userName)"
            print("🚀 触发上传并显示Toast")
        } else {
            toastMessage = "已连接到 \(server.userName)"
            print("🌐 浏览模式：仅选择服务器，不触发上传")
        }
        
        isPresented = false
        showToast = true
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
                    
                    // 保存服务器信息
                    var manualServerInfo = serverInfo
                    manualServerInfo.port = manualPort
                    selectedServer = manualServerInfo
                    
                    print("✅ 测试成功，显示确认按钮")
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
        
        // 根据模式决定是否触发上传
        if triggerUpload {
            shouldStartUpload = true
            toastMessage = "开始上传到 \(manualIP)"
            print("🚀 手动配置服务器，触发上传并显示Toast")
        } else {
            toastMessage = "已连接到 \(manualIP)"
            print("🌐 浏览模式：手动配置服务器，不触发上传")
        }
        
        isPresented = false
        showToast = true
    }
}
