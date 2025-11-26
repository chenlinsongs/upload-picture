import SwiftUI
import PhotosUI // 导入 PhotosUI 框架
import Photos // 导入 Photos 框架用于处理 Live Photo
import AVFoundation // 导入 AVFoundation 用于处理视频
import AVKit // 导入 AVKit 用于视频播放
import SystemConfiguration // 用于获取网络信息
import Combine // 导入 Combine 框架以支持 ObservableObject
import ImageIO // 用于读取和保留EXIF数据

// MARK: - 服务器信息模型
struct ServerInfo: Codable, Identifiable, Equatable {
    let hostName: String
    let userHome: String
    let osVersion: String
    let computerName: String
    let success: Bool
    let osArch: String
    let ipAddress: String
    let osName: String
    let userName: String
    let timestamp: Int64
    
    var id: String { ipAddress }
    var port: String = ""  // 用于存储发现的端口（不参与JSON解析）
    
    // 自定义编码键，排除port字段
    enum CodingKeys: String, CodingKey {
        case hostName
        case userHome
        case osVersion
        case computerName
        case success
        case osArch
        case ipAddress
        case osName
        case userName
        case timestamp
    }
    
    // 显示名称
    var displayName: String {
        return "\(computerName) (\(ipAddress):\(port))"
    }
    
    static func == (lhs: ServerInfo, rhs: ServerInfo) -> Bool {
        return lhs.ipAddress == rhs.ipAddress && lhs.port == rhs.port
    }
}

// MARK: - 服务器发现管理器
class ServerDiscoveryManager: ObservableObject {
    @Published var discoveredServers: [ServerInfo] = []
    @Published var isScanning: Bool = false
    @Published var scanProgress: String = ""
    @Published var scanCompleted: Bool = false
    @Published var scannedIPCount: Int = 0
    @Published var totalIPCount: Int = 0
    
    private let portRange = 49153...49155  // 端口范围（3个端口：49153, 49154, 49155）
    private var scanTask: Task<Void, Never>?
    private let maxScanHosts = 5000  // 最大扫描主机数（防止内存溢出）
    private let maxConcurrentScans = 50  // 最大并发扫描数（加快扫描速度）
    
    enum ScanMode {
        case quick    // 快速扫描：当前IP附近的地址
        case full     // 完整扫描：整个子网
    }
    
    // 网络接口信息结构
    struct NetworkInterface {
        let ipAddress: String
        let subnetMask: String
        let interfaceName: String
        
        // 判断是否是有效的局域网地址
        var isValidLocalNetwork: Bool {
            let components = ipAddress.split(separator: ".").compactMap { Int($0) }
            guard components.count == 4 else { return false }
            
            let first = components[0]
            let second = components[1]
            
            // 过滤掉链路本地地址 (169.254.x.x)
            if first == 169 && second == 254 {
                return false
            }
            
            // 只保留私有IP地址
            // 10.0.0.0 - 10.255.255.255 (10.0.0.0/8)
            if first == 10 {
                return true
            }
            
            // 172.16.0.0 - 172.31.255.255 (172.16.0.0/12)
            if first == 172 && (second >= 16 && second <= 31) {
                return true
            }
            
            // 192.168.0.0 - 192.168.255.255 (192.168.0.0/16)
            if first == 192 && second == 168 {
                return true
            }
            
            return false
        }
        
        // 计算该接口的主机数量
        var hostCount: Int {
            guard let maskInt = ServerDiscoveryManager.ipToUInt32(subnetMask) else { return 0 }
            let hostBits = ~maskInt
            return Int(hostBits) - 1  // 减去网络地址和广播地址
        }
    }
    
    // 将IP字符串转换为32位整数（静态方法）
    static func ipToUInt32(_ ip: String) -> UInt32? {
        let components = ip.split(separator: ".").compactMap { UInt32($0) }
        guard components.count == 4 else { return nil }
        return (components[0] << 24) | (components[1] << 16) | (components[2] << 8) | components[3]
    }
    
    // 获取本地局域网IP列表及子网掩码
    func getLocalNetworkInterfaces() -> [NetworkInterface] {
        var interfaces: [NetworkInterface] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        
        guard getifaddrs(&ifaddr) == 0 else { return [] }
        defer { freeifaddrs(ifaddr) }
        
        var ptr = ifaddr
        while ptr != nil {
            defer { ptr = ptr?.pointee.ifa_next }
            
            guard let interface = ptr?.pointee else { continue }
            let addrFamily = interface.ifa_addr.pointee.sa_family
            
            // 只处理IPv4地址
            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                
                // 只获取WiFi和以太网接口（排除回环地址）
                if name.starts(with: "en") || name.starts(with: "bridge") {
                    // 获取IP地址
                    var addr = interface.ifa_addr.pointee
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    
                    if getnameinfo(&addr, socklen_t(interface.ifa_addr.pointee.sa_len),
                                   &hostname, socklen_t(hostname.count),
                                   nil, 0, NI_NUMERICHOST) == 0 {
                        let ipAddress = String(cString: hostname)
                        
                        if !ipAddress.isEmpty && ipAddress != "127.0.0.1" {
                            // 获取子网掩码
                            var netmaskAddr = interface.ifa_netmask.pointee
                            var netmaskHostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                            
                            if getnameinfo(&netmaskAddr, socklen_t(interface.ifa_netmask.pointee.sa_len),
                                           &netmaskHostname, socklen_t(netmaskHostname.count),
                                           nil, 0, NI_NUMERICHOST) == 0 {
                                let subnetMask = String(cString: netmaskHostname)
                                
                                let interface = NetworkInterface(
                                    ipAddress: ipAddress,
                                    subnetMask: subnetMask,
                                    interfaceName: name
                                )
                                
                                // 只保留有效的局域网接口
                                if interface.isValidLocalNetwork {
                                    interfaces.append(interface)
                                    print("✅ 发现有效网络接口: \(name), IP: \(ipAddress), 子网掩码: \(subnetMask), 主机数: \(interface.hostCount)")
                                } else {
                                    print("⚠️  跳过无效接口: \(name), IP: \(ipAddress) (非局域网地址)")
                                }
                            }
                        }
                    }
                }
            }
        }
        return interfaces
    }
    
    // 兼容旧接口
    func getLocalNetworkIPs() -> [String] {
        return getLocalNetworkInterfaces().map { $0.ipAddress }
    }
    
    // 将IP字符串转换为32位整数
    func ipToUInt32(_ ip: String) -> UInt32? {
        let components = ip.split(separator: ".").compactMap { UInt32($0) }
        guard components.count == 4 else { return nil }
        return (components[0] << 24) | (components[1] << 16) | (components[2] << 8) | components[3]
    }
    
    // 将32位整数转换为IP字符串
    func uint32ToIP(_ value: UInt32) -> String {
        let octet1 = (value >> 24) & 0xFF
        let octet2 = (value >> 16) & 0xFF
        let octet3 = (value >> 8) & 0xFF
        let octet4 = value & 0xFF
        return "\(octet1).\(octet2).\(octet3).\(octet4)"
    }
    
    // 根据IP和子网掩码计算子网内的所有IP地址
    func calculateSubnetIPs(ipAddress: String, subnetMask: String) -> [String] {
        guard let ipInt = ServerDiscoveryManager.ipToUInt32(ipAddress),
              let maskInt = ServerDiscoveryManager.ipToUInt32(subnetMask) else {
            print("❌ 无效的IP或子网掩码")
            return [ipAddress]
        }
        
        // 计算网络地址（IP & Mask）
        let networkAddress = ipInt & maskInt
        
        // 计算广播地址（网络地址 | ~Mask）
        let broadcastAddress = networkAddress | ~maskInt
        
        // 计算主机数量
        let hostCount = broadcastAddress - networkAddress - 1  // 排除网络地址和广播地址
        
        print("📊 子网信息:")
        print("   IP地址: \(ipAddress)")
        print("   子网掩码: \(subnetMask)")
        print("   网络地址: \(uint32ToIP(networkAddress))")
        print("   广播地址: \(uint32ToIP(broadcastAddress))")
        print("   可用主机数: \(hostCount)")
        
        // 检查是否超过最大扫描数量
        if hostCount > maxScanHosts {
            print("⚠️  警告: 子网过大(\(hostCount)个主机)，限制为\(maxScanHosts)个主机")
            // 只扫描部分IP（从当前IP附近开始）
            let currentIP = ipInt
            let halfRange = UInt32(maxScanHosts / 2)
            let startIP = max(networkAddress + 1, currentIP > halfRange ? currentIP - halfRange : networkAddress + 1)
            let endIP = min(broadcastAddress - 1, startIP + UInt32(maxScanHosts))
            
            var ips: [String] = []
            for host in startIP...endIP {
                ips.append(uint32ToIP(host))
            }
            return ips
        }
        
        // 生成所有可用IP地址（排除网络地址和广播地址）
        var ips: [String] = []
        for host in (networkAddress + 1)..<broadcastAddress {
            ips.append(uint32ToIP(host))
        }
        
        return ips
    }
    
    // 生成附近IP范围（快速扫描用）
    func generateNearbyIPs(from interfaces: [NetworkInterface], range: Int = 50) -> [String] {
        var allIPs = Set<String>()
        
        for interface in interfaces {
            guard let ipInt = ServerDiscoveryManager.ipToUInt32(interface.ipAddress),
                  let maskInt = ServerDiscoveryManager.ipToUInt32(interface.subnetMask) else {
                continue
            }
            
            // 计算网络地址和广播地址
            let networkAddress = ipInt & maskInt
            let broadcastAddress = networkAddress | ~maskInt
            
            // 计算当前IP前后各range个地址
            let startIP = max(networkAddress + 1, ipInt > UInt32(range) ? ipInt - UInt32(range) : networkAddress + 1)
            let endIP = min(broadcastAddress - 1, ipInt + UInt32(range))
            
            print("📍 快速扫描: \(interface.ipAddress) 附近 ±\(range)个地址")
            print("   扫描范围: \(uint32ToIP(startIP)) - \(uint32ToIP(endIP))")
            
            for host in startIP...endIP {
                allIPs.insert(uint32ToIP(host))
            }
        }
        
        return Array(allIPs)
    }
    
    // 生成局域网IP范围（根据子网掩码智能计算）
    func generateNetworkIPs(from interfaces: [NetworkInterface]) -> [String] {
        var allIPs = Set<String>()
        
        // 先计算总数
        let totalHosts = interfaces.reduce(0) { $0 + $1.hostCount }
        
        if totalHosts > maxScanHosts {
            print("⚠️  警告: 所有接口总共 \(totalHosts) 个主机，超过限制 \(maxScanHosts)")
            print("⚠️  将优先扫描第一个接口附近的IP地址")
        }
        
        for interface in interfaces {
            let subnetIPs = calculateSubnetIPs(
                ipAddress: interface.ipAddress,
                subnetMask: interface.subnetMask
            )
            allIPs.formUnion(subnetIPs)
            
            // 如果已经达到最大数量，停止添加
            if allIPs.count >= maxScanHosts {
                print("⚠️  已达到最大扫描数量 \(maxScanHosts)，停止添加更多IP")
                break
            }
        }
        
        return Array(allIPs)
    }
    
    // 兼容旧接口（扫描相邻的多个C类网段）
    func generateNetworkIPs(from baseIP: String) -> [String] {
        let components = baseIP.split(separator: ".").map { String($0) }
        guard components.count == 4, let thirdOctet = Int(components[2]) else { return [baseIP] }
        
        let prefix = "\(components[0]).\(components[1])"
        var ips: [String] = []
        
        // 扫描相邻的5个C类网段（当前段±2），覆盖更大范围
        let rangeStart = max(0, thirdOctet - 2)
        let rangeEnd = min(255, thirdOctet + 2)
        
        for thirdPart in rangeStart...rangeEnd {
            for fourthPart in 1...254 {
                ips.append("\(prefix).\(thirdPart).\(fourthPart)")
            }
        }
        
        return ips
    }
    
    // 检查服务器是否存活
    func checkServer(ip: String, port: Int) async -> ServerInfo? {
        let urlString = "http://\(ip):\(port)/image/server-info"
        guard let url = URL(string: urlString) else { return nil }
        
        var request = URLRequest(url: url)
        request.timeoutInterval = 1  // 1000毫秒超时（快速扫描）
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            
            // 打印详细的响应信息
            if ip == "192.168.18.147" {
                print("📡 收到服务器响应:")
                print("   URL: \(urlString)")
                print("   数据大小: \(data.count) 字节")
                if let responseString = String(data: data, encoding: .utf8) {
                    print("   响应内容: \(responseString)")
                }
            }
            
            guard let httpResponse = response as? HTTPURLResponse else {
                print("❌ 响应类型错误")
                return nil
            }
            
            print("   HTTP状态码: \(httpResponse.statusCode)")
            
            guard httpResponse.statusCode == 200 else {
                print("❌ HTTP状态码不是200")
                return nil
            }
            
            // 尝试解析JSON
            var serverInfo: ServerInfo
            do {
                serverInfo = try JSONDecoder().decode(ServerInfo.self, from: data)
            } catch {
                print("❌ JSON解析失败: \(error)")
                if let jsonString = String(data: data, encoding: .utf8) {
                    print("   原始JSON: \(jsonString)")
                }
                return nil
            }
            
            serverInfo.port = String(port)
            
            // 成功找到服务器，打印详细信息
            print("🎉 成功连接服务器: \(ip):\(port)")
            print("   服务器名称: \(serverInfo.computerName)")
            
            return serverInfo
        } catch {
            // 只在特定IP打印错误（避免日志过多）
            if ip == "192.168.18.147" {
                print("❌ 连接 \(ip):\(port) 失败: \(error.localizedDescription)")
                print("   错误详情: \(error)")
            }
            return nil
        }
    }
    
    // 开始扫描局域网内的服务器
    func startScanning(mode: ScanMode = .full, currentServerHost: String = "") {
        // 取消之前的扫描任务
        scanTask?.cancel()
        scanTask = nil
        
        // 重置状态
        discoveredServers = []
        isScanning = false
        scanProgress = ""
        scanCompleted = false
        scannedIPCount = 0
        totalIPCount = 0
        
        // 短暂延迟，确保之前的任务完全取消
        Task {
            try? await Task.sleep(nanoseconds: 100_000_000) // 0.1秒
            
            await startActualScanning(mode: mode, currentServerHost: currentServerHost)
        }
    }
    
    // 实际执行扫描
    private func startActualScanning(mode: ScanMode, currentServerHost: String) async {
        scanTask = Task {
            // ========== 步骤1: 切换到主线程，更新UI状态 ==========
            // await - 等待主线程有空闲时执行
            // MainActor.run - 确保代码在主线程（UI线程）上执行
            // 说明：SwiftUI的所有UI更新必须在主线程进行，这里更新三个状态变量
            await MainActor.run {
                isScanning = true                        // ← 主线程执行：设置扫描状态为"进行中"
                discoveredServers = []                   // ← 主线程执行：清空之前发现的服务器列表
                scanProgress = "正在获取本地网络信息..."    // ← 主线程执行：更新进度提示文本
            }
            // ← 等待主线程执行完毕后，才会继续执行下面的代码
            
            print("🔍 开始扫描 - 模式: \(mode == .quick ? "快速" : "完整")")
            
            // ========== 步骤2: 在后台线程获取网络接口（耗时操作） ==========
            let interfaces = getLocalNetworkInterfaces()  // ← 后台线程执行：获取本地网络接口信息
            guard !interfaces.isEmpty else {
                // ========== 步骤3: 如果失败，再次切换到主线程更新UI ==========
                await MainActor.run {
                    isScanning = false                   // ← 主线程执行：停止扫描状态
                    scanProgress = "无法获取本地网络信息"  // ← 主线程执行：显示错误信息
                    scanCompleted = true
                }
                return
            }
            
            print("🔍 发现 \(interfaces.count) 个网络接口")
            for interface in interfaces {
                print("   \(interface.interfaceName): \(interface.ipAddress)/\(interface.subnetMask)")
            }
            
            // 根据模式选择要扫描的IP列表
            var ipsToScan: [String] = []
            var warningMessage = ""
            
            switch mode {
            case .quick:
                // 快速扫描：扫描当前IP附近的地址
                ipsToScan = generateNearbyIPs(from: interfaces, range: 50)
                print("🔍 快速扫描模式：扫描iPhone IP附近的地址")
            case .full:
                // 完整扫描：根据子网掩码扫描整个子网
                let totalHosts = interfaces.reduce(0) { $0 + $1.hostCount }
                ipsToScan = generateNetworkIPs(from: interfaces)
                print("🔍 完整扫描模式：根据子网掩码扫描整个子网")
                
                if totalHosts > maxScanHosts {
                    warningMessage = "（子网过大，已限制扫描范围）"
                }
            }
            
            let totalScans = ipsToScan.count * portRange.count
            var scannedCount = 0
            
            let scanModeText = mode == .quick ? "附近地址" : "整个子网"
            
            
            // 设置总扫描数用于进度显示
            await MainActor.run {
                self.totalIPCount = totalScans
            }
            print("📊 扫描参数:")
            print("   IP数量: \(ipsToScan.count)")
            print("   端口数量: \(portRange.count)")
            print("   总扫描数: \(totalScans)")
            print("   最大并发: \(maxConcurrentScans)")
            
            // ========== 切换到主线程，更新扫描进度UI ==========
            await MainActor.run {
                scanProgress = "开始扫描\(scanModeText)，共 \(totalScans) 个地址...\(warningMessage)"  // ← 主线程执行：显示扫描信息
            }
            
            // 优化扫描顺序：如果有已配置的服务器IP，优先扫描
            var sortedIPs = ipsToScan
            // 如果当前配置的serverHost在扫描列表中，优先扫描它
            if !currentServerHost.isEmpty, let index = sortedIPs.firstIndex(of: currentServerHost) {
                let priorityIP = sortedIPs.remove(at: index)
                sortedIPs.insert(priorityIP, at: 0)
                print("🎯 优先扫描已配置的服务器: \(priorityIP)")
            }
            
            // 使用并发扫描（带并发控制）- 优先扫描49153端口
            let semaphore = AsyncSemaphore(value: maxConcurrentScans)
            print("🚦 创建新的信号量，并发数: \(maxConcurrentScans)")
            print("🎯 扫描策略：优先扫描端口49153，逐端口扫描所有IP")
            
            // 外层循环端口，内层循环IP - 优先扫描49153端口的所有IP
            for port in portRange {
                // 如果已经找到服务器且任务被取消，提前退出
                if Task.isCancelled {
                    break
                }
                
                // ========== 切换到主线程，更新当前扫描的端口号 ==========
                await MainActor.run {
                    self.scanProgress = "正在扫描端口 \(port)... (\(scannedCount)/\(totalScans))"  // ← 主线程执行：显示当前扫描端口
                }
                print("🔍 开始扫描端口: \(port)")
                
                await withTaskGroup(of: ServerInfo?.self) { group in
                    // ========== 阶段1：快速创建任务（几毫秒） ==========
                    // 说明：这个循环是串行的，但只是快速创建任务，不等待任务完成
                    // 创建出来的任务会在后台并行执行（受信号量控制并发数）
                    for ip in sortedIPs {              // ┐
                        group.addTask {                // │ 串行创建任务
                            // 等待信号量（控制并发数）
                            await semaphore.wait()
                            
                            // 如果任务被取消，释放信号量后返回
                            if Task.isCancelled {
                                await semaphore.signal()
                                return nil
                            }
                            
                            let result = await self.checkServer(ip: ip, port: port)  // ← 后台线程执行：检查服务器（网络请求）│ 但任务并行执行
                            
                            // 释放信号量
                            await semaphore.signal()
                            
                            // ========== 切换到主线程，更新扫描计数和进度 ==========
                            await MainActor.run {
                                scannedCount += 1  // ← 主线程执行：增加扫描计数（修改共享状态）
                                // 降低UI更新频率：每10个IP更新一次，减少抖动
                                // 特殊处理：第一次、每10个、或完成时更新
                                if scannedCount == 1 || scannedCount % 10 == 0 || scannedCount == totalScans {
                                    self.scannedIPCount = scannedCount  // 同步更新Published属性
                                }
                                if mode == .quick || scannedCount % 50 == 0 {
                                    self.scanProgress = "扫描端口 \(port)... \(scannedCount)/\(totalScans)"  // ← 主线程执行：更新进度显示
                                }
                            }
                            
                            return result              // │
                        }                              // │
                    }                                  // ┘
                    // ← 此时所有任务已创建完毕，任务们正在后台并行执行中...
                    
                    // ========== 阶段2：等待并收集结果（几秒） ==========
                    // 说明：这个循环按任务完成顺序逐个收集结果，不是按创建顺序
                    // 谁先完成，谁的结果先被处理（串行处理，但与任务执行时间重叠）
                    for await serverInfo in group {    // ┐
                        if let serverInfo = serverInfo {
                            // ========== 切换到主线程，添加发现的服务器到列表 ==========
                            await MainActor.run {      // │ 串行收集结果
                                if !discoveredServers.contains(where: { $0.id == serverInfo.id && $0.port == serverInfo.port }) {
                                    discoveredServers.append(serverInfo)  // ← 主线程执行：修改服务器列表（触发UI更新）
                                    print("✅ 发现服务器: \(serverInfo.displayName) (端口: \(port))")  // │ 谁先完成谁先处理
                                }
                            }
                        }
                    }                                  // ┘
                    // ← 此时所有任务已完成，所有结果已收集
                }
                
                // 如果在当前端口找到了服务器，记录日志
                // ========== 切换到主线程，获取当前端口的服务器列表（只读操作） ==========
                let serversOnThisPort = await MainActor.run { 
                    discoveredServers.filter { $0.port == String(port) }  // ← 主线程执行：读取服务器列表
                }
                if !serversOnThisPort.isEmpty {
                    print("✅ 端口 \(port) 找到 \(serversOnThisPort.count) 个服务器")
                } else {
                    print("⚪️ 端口 \(port) 未找到服务器")
                }
            }
            
            // ========== 步骤N（最后）: 扫描完成，切换到主线程更新最终状态 ==========
            await MainActor.run {
                isScanning = false  // ← 主线程执行：停止扫描状态
                scanCompleted = true
                if discoveredServers.isEmpty {
                    scanProgress = "未发现可用服务器"  // ← 主线程执行：显示未发现服务器
                    print("❌ 扫描完成：未发现服务器")
                } else {
                    scanProgress = "发现 \(discoveredServers.count) 个服务器"  // ← 主线程执行：显示发现的服务器数量
                    print("✅ 扫描完成：发现 \(discoveredServers.count) 个服务器")
                }
            }
            
            print("🏁 扫描任务结束")
        }
    }
    
    // 停止扫描
    func stopScanning() {
        scanTask?.cancel()
        isScanning = false
        scanCompleted = false  // 手动停止不算"完成"，避免显示手动输入区域
        scanProgress = "扫描已停止"
    }
    
    // 触发本地网络权限请求
    func triggerLocalNetworkPermission() {
        Task {
            // 尝试连接本地地址以触发权限弹窗
            let testURL = URL(string: "http://224.0.0.251:5353")!  // mDNS地址
            var request = URLRequest(url: testURL)
            request.timeoutInterval = 0.1
            
            do {
                _ = try await URLSession.shared.data(for: request)
            } catch {
                // 预期会失败，但会触发权限弹窗
                print("本地网络权限已触发")
            }
        }
    }
}

// MARK: - 缩略图缓存（提升加载速度）
class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, UIImage>()
    
    init() {
        // 设置缓存容量限制（激进优化：进一步降低以防止内存溢出）
        cache.countLimit = 50  // 最多缓存50个缩略图
        cache.totalCostLimit = 15 * 1024 * 1024  // 最多15MB内存
    }
    
    func thumbnail(for identifier: String) -> UIImage? {
        return cache.object(forKey: identifier as NSString)
    }
    
    func setThumbnail(_ image: UIImage, for identifier: String) {
        cache.setObject(image, forKey: identifier as NSString)
    }
    
    func clearCache() {
        cache.removeAllObjects()
        print("🗑️ 缩略图缓存已清空")
    }
}

// MARK: - 媒体元数据提取工具
struct MediaMetadata {
    let fileName: String
    let fileSize: Int64
    let duration: TimeInterval?
    let pixelWidth: Int
    let pixelHeight: Int
    let creationDate: Date?
    let mediaType: PHAssetMediaType
    let isLivePhoto: Bool
    
    // 格式化文件大小
    var formattedFileSize: String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: fileSize)
    }
    
    // 格式化时长
    var formattedDuration: String? {
        guard let duration = duration else { return nil }
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
    
    // 从 PHAsset 快速提取元数据
    static func extract(from asset: PHAsset, fileName: String) -> MediaMetadata {
        let resources = PHAssetResource.assetResources(for: asset)
        let fileSize = resources.first?.value(forKey: "fileSize") as? Int64 ?? 0
        
        return MediaMetadata(
            fileName: fileName,
            fileSize: fileSize,
            duration: asset.mediaType == .video ? asset.duration : nil,
            pixelWidth: asset.pixelWidth,
            pixelHeight: asset.pixelHeight,
            creationDate: asset.creationDate,
            mediaType: asset.mediaType,
            isLivePhoto: asset.mediaSubtypes.contains(.photoLive)
        )
    }
}

// MARK: - 异步信号量（控制并发数）
actor AsyncSemaphore {
    private var count: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []
    
    init(value: Int) {
        self.count = value
    }
    
    func wait() async {
        count -= 1
        if count >= 0 {
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }
    
    func signal() {
        count += 1
        if !waiters.isEmpty {
            let continuation = waiters.removeFirst()
            continuation.resume()
        }
    }
}

// MARK: - 视频元数据处理工具
class VideoMetadataHelper {
    // 完整的视频元数据结构
    struct CompleteMetadata: Codable {
        // 基本信息
        let duration: Double
        let fileSize: Int64
        let creationDate: String?
        
        // 视频轨道信息
        let videoWidth: Int?
        let videoHeight: Int?
        let videoCodec: String?
        let videoBitrate: Int?
        let frameRate: Double?
        
        // 音频轨道信息
        let audioCodec: String?
        let audioBitrate: Int?
        let audioChannels: Int?
        let audioSampleRate: Double?
        
        // GPS位置
        let gpsLatitude: Double?
        let gpsLongitude: Double?
        let gpsAltitude: Double?
        
        // 设备信息
        let make: String?  // 制造商
        let model: String?  // 设备型号
        let software: String?  // 软件版本
        
        // QuickTime元数据
        let metadata: [String: String]?
        
        // 可用的元数据格式列表
        let availableMetadataFormats: [String]?
    }
    
    // 提取完整的视频元数据（可序列化为JSON）
    static func extractCompleteMetadata(from videoURL: URL, asset: PHAsset? = nil) async -> CompleteMetadata {
        let avAsset = AVURLAsset(url: videoURL)
        
        // 基本信息
        let duration = try? await avAsset.load(.duration).seconds
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: videoURL.path)[.size] as? Int64) ?? 0
        
        // 创建日期（优先使用PHAsset的creationDate）
        var creationDateString: String?
        if let assetCreationDate = asset?.creationDate {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            creationDateString = formatter.string(from: assetCreationDate)
        } else if let date = await extractCreationDate(from: videoURL) {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            creationDateString = formatter.string(from: date)
        }
        
        // 视频轨道信息
        var videoWidth: Int?
        var videoHeight: Int?
        var videoCodec: String?
        var videoBitrate: Int?
        var frameRate: Double?
        
        if let videoTracks = try? await avAsset.loadTracks(withMediaType: .video), let videoTrack = videoTracks.first {
            if let size = try? await videoTrack.load(.naturalSize) {
                videoWidth = Int(size.width)
                videoHeight = Int(size.height)
            }
            
            // 编码格式
            if let formatDescriptions = try? await videoTrack.load(.formatDescriptions) {
                for description in formatDescriptions {
                    let codecType = CMFormatDescriptionGetMediaSubType(description)
                    videoCodec = fourCharCodeToString(codecType)
                }
            }
            
            // 比特率
            if let dataRate = try? await videoTrack.load(.estimatedDataRate) {
                videoBitrate = Int(dataRate)
            }
            
            // 帧率
            if let nominalFrameRate = try? await videoTrack.load(.nominalFrameRate) {
                frameRate = Double(nominalFrameRate)
            }
        }
        
        // 音频轨道信息
        var audioCodec: String?
        var audioBitrate: Int?
        var audioChannels: Int?
        var audioSampleRate: Double?
        
        if let audioTracks = try? await avAsset.loadTracks(withMediaType: .audio), let audioTrack = audioTracks.first {
            // 编码格式
            if let formatDescriptions = try? await audioTrack.load(.formatDescriptions) {
                for description in formatDescriptions {
                    let codecType = CMFormatDescriptionGetMediaSubType(description)
                    audioCodec = fourCharCodeToString(codecType)
                    
                    // 音频参数
                    if let basicDescription = CMAudioFormatDescriptionGetStreamBasicDescription(description) {
                        audioChannels = Int(basicDescription.pointee.mChannelsPerFrame)
                        audioSampleRate = basicDescription.pointee.mSampleRate
                    }
                }
            }
            
            // 比特率
            if let dataRate = try? await audioTrack.load(.estimatedDataRate) {
                audioBitrate = Int(dataRate)
            }
        }
        
        // GPS位置
        var gpsLatitude: Double?
        var gpsLongitude: Double?
        var gpsAltitude: Double?
        
        if let location = await extractGPSLocation(from: videoURL) {
            gpsLatitude = location.latitude
            gpsLongitude = location.longitude
        }
        
        // 从元数据提取GPS高度
        if let commonMetadata = try? await avAsset.load(.commonMetadata) {
            for item in commonMetadata {
                if let key = item.key as? String, key.contains("altitude") || key.contains("Altitude") {
                    if let numberValue = try? await item.load(.value) as? NSNumber {
                        gpsAltitude = numberValue.doubleValue
                    }
                }
            }
        }
        
        // 设备信息
        var make: String?
        var model: String?
        var software: String?
        
        if let commonMetadata = try? await avAsset.load(.commonMetadata) {
            for item in commonMetadata {
                if item.commonKey == .commonKeyMake {
                    make = try? await item.load(.stringValue)
                } else if item.commonKey == .commonKeyModel {
                    model = try? await item.load(.stringValue)
                } else if item.commonKey == .commonKeySoftware {
                    software = try? await item.load(.stringValue)
                }
            }
        }
        
        // QuickTime元数据（转换为可序列化的字典）
        var metadataDict: [String: String] = [:]
        if let commonMetadata = try? await avAsset.load(.commonMetadata) {
            for item in commonMetadata {
                let key = item.commonKey?.rawValue ?? (item.key as? String)
                if let key = key {
                    if let stringValue = try? await item.load(.stringValue) {
                        metadataDict[key] = stringValue
                    } else if let numberValue = try? await item.load(.value) as? NSNumber {
                        metadataDict[key] = numberValue.description
                    } else if let dateValue = try? await item.load(.dateValue) {
                        metadataDict[key] = dateValue.description
                    }
                }
            }
        }
        
        // 所有格式的元数据
        if let availableFormats = try? await avAsset.load(.availableMetadataFormats) {
            for format in availableFormats {
                let items = try? await avAsset.loadMetadata(for: format)
                if let items = items {
                    for item in items {
                        if let key = item.key as? String {
                            if let stringValue = try? await item.load(.stringValue) {
                                metadataDict["\(format).\(key)"] = stringValue
                            } else if let numberValue = try? await item.load(.value) as? NSNumber {
                                metadataDict["\(format).\(key)"] = numberValue.description
                            }
                        }
                    }
                }
            }
        }
        
        // 可用的元数据格式列表
        let availableFormats = (try? await avAsset.load(.availableMetadataFormats))?.map { $0.rawValue } ?? []
        
        return CompleteMetadata(
            duration: duration ?? 0,
            fileSize: fileSize,
            creationDate: creationDateString,
            videoWidth: videoWidth,
            videoHeight: videoHeight,
            videoCodec: videoCodec,
            videoBitrate: videoBitrate,
            frameRate: frameRate,
            audioCodec: audioCodec,
            audioBitrate: audioBitrate,
            audioChannels: audioChannels,
            audioSampleRate: audioSampleRate,
            gpsLatitude: gpsLatitude,
            gpsLongitude: gpsLongitude,
            gpsAltitude: gpsAltitude,
            make: make,
            model: model,
            software: software,
            metadata: metadataDict.isEmpty ? nil : metadataDict,
            availableMetadataFormats: availableFormats.isEmpty ? nil : availableFormats
        )
    }
    
    // 从视频URL提取元数据（保留原有方法）
    static func extractMetadata(from videoURL: URL) async -> [String: Any]? {
        let asset = AVURLAsset(url: videoURL)
        var metadata: [String: Any] = [:]
        
        // 提取通用元数据
        if let commonMetadata = try? await asset.load(.commonMetadata) {
            for item in commonMetadata {
                if let key = item.commonKey?.rawValue,
                   let value = try? await item.load(.value) {
                    metadata[key] = value
                }
            }
        }
        
        // 提取QuickTime元数据
        if let availableFormats = try? await asset.load(.availableMetadataFormats) {
            for format in availableFormats {
                if let items = try? await asset.loadMetadata(for: format) {
                    for item in items {
                        if let key = item.key as? String,
                           let value = try? await item.load(.value) {
                            metadata[key] = value
                        }
                    }
                }
            }
        }
        
        return metadata.isEmpty ? nil : metadata
    }
    
    // 提取创建时间
    static func extractCreationDate(from videoURL: URL) async -> Date? {
        let asset = AVURLAsset(url: videoURL)
        
        // 方法1: 从commonMetadata获取
        if let commonMetadata = try? await asset.load(.commonMetadata) {
            for item in commonMetadata {
                if item.commonKey == .commonKeyCreationDate {
                    if let dateString = try? await item.load(.stringValue) {
                        let formatter = ISO8601DateFormatter()
                        return formatter.date(from: dateString)
                    } else if let date = try? await item.load(.dateValue) {
                        return date
                    }
                }
            }
        }
        
        // 方法2: 从文件属性获取
        if let attributes = try? FileManager.default.attributesOfItem(atPath: videoURL.path),
           let creationDate = attributes[.creationDate] as? Date {
            return creationDate
        }
        
        return nil
    }
    
    // 提取GPS位置信息
    static func extractGPSLocation(from videoURL: URL) async -> (latitude: Double, longitude: Double)? {
        let asset = AVURLAsset(url: videoURL)
        
        if let commonMetadata = try? await asset.load(.commonMetadata) {
            for item in commonMetadata {
                if item.commonKey == .commonKeyLocation {
                    if let locationString = try? await item.load(.stringValue) {
                        // 解析位置字符串 (格式: "+37.7749-122.4194/")
                        return parseLocationString(locationString)
                    }
                }
            }
        }
        
        // QuickTime格式的GPS
        if let availableFormats = try? await asset.load(.availableMetadataFormats) {
            for format in availableFormats {
                if let items = try? await asset.loadMetadata(for: format) {
                    for item in items {
                        if let key = item.key as? String {
                            if key.contains("GPS") || key.contains("location") {
                                if let value = try? await item.load(.value) {
                                    print("GPS元数据: \(key) = \(value)")
                                }
                            }
                        }
                    }
                }
            }
        }
        
        return nil
    }
    
    // 解析位置字符串
    private static func parseLocationString(_ locationString: String) -> (latitude: Double, longitude: Double)? {
        // QuickTime位置格式: "+37.7749-122.4194/" 或类似格式
        let cleanString = locationString.replacingOccurrences(of: "/", with: "")
        
        // 尝试正则匹配
        let pattern = "([+-]?\\d+\\.?\\d*)([+-]\\d+\\.?\\d*)"
        if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
            let nsString = cleanString as NSString
            let results = regex.matches(in: cleanString, options: [], range: NSRange(location: 0, length: nsString.length))
            
            if let match = results.first, match.numberOfRanges >= 3 {
                let latString = nsString.substring(with: match.range(at: 1))
                let lonString = nsString.substring(with: match.range(at: 2))
                
                if let lat = Double(latString), let lon = Double(lonString) {
                    return (lat, lon)
                }
            }
        }
        
        return nil
    }
    
    // 提取视频信息（分辨率、时长、编码等）
    static func extractVideoInfo(from videoURL: URL) async -> (duration: Double, width: Int, height: Int, codec: String?)? {
        let asset = AVURLAsset(url: videoURL)
        
        guard let tracks = try? await asset.loadTracks(withMediaType: .video), let track = tracks.first else {
            return nil
        }
        
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let size = (try? await track.load(.naturalSize)) ?? .zero
        let width = Int(size.width)
        let height = Int(size.height)
        
        // 提取编码格式
        var codec: String?
        if let formatDescriptions = try? await track.load(.formatDescriptions) {
            for description in formatDescriptions {
                let codecType = CMFormatDescriptionGetMediaSubType(description)
                codec = fourCharCodeToString(codecType)
            }
        }
        
        return (duration, width, height, codec)
    }
    
    // 将FourCC转换为字符串
    private static func fourCharCodeToString(_ code: FourCharCode) -> String {
        let bytes: [CChar] = [
            CChar((code >> 24) & 0xff),
            CChar((code >> 16) & 0xff),
            CChar((code >> 8) & 0xff),
            CChar(code & 0xff),
            0
        ]
        return String(cString: bytes)
    }
    
    // 打印视频元数据信息（用于调试）
    static func printMetadata(from videoURL: URL) async {
        print("🎬 视频元数据信息:")
        print("   文件: \(videoURL.lastPathComponent)")
        
        // 创建时间
        if let creationDate = await extractCreationDate(from: videoURL) {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            print("   📅 创建时间: \(formatter.string(from: creationDate))")
        } else {
            print("   ⚠️ 未找到创建时间")
        }
        
        // GPS位置
        if let gps = await extractGPSLocation(from: videoURL) {
            print("   📍 GPS位置: 纬度 \(gps.latitude), 经度 \(gps.longitude)")
        }
        
        // 视频信息
        if let info = await extractVideoInfo(from: videoURL) {
            print("   📐 分辨率: \(info.width) x \(info.height)")
            print("   ⏱️ 时长: \(String(format: "%.1f", info.duration))秒")
            if let codec = info.codec {
                print("   🎞️ 编码: \(codec)")
            }
        }
        
        // 其他元数据
        let asset = AVURLAsset(url: videoURL)
        if let commonMetadata = try? await asset.load(.commonMetadata) {
            print("   📦 元数据项数: \(commonMetadata.count)")
            
            // 详细元数据（可选）
            for item in commonMetadata {
                if let key = item.commonKey?.rawValue {
                    let stringValue = try? await item.load(.stringValue)
                    let numberValue = try? await item.load(.value) as? NSNumber
                    let dateValue = try? await item.load(.dateValue)
                    
                    if let value = stringValue ?? numberValue?.description ?? dateValue?.description {
                        print("   ℹ️ \(key): \(value)")
                    }
                }
            }
        }
    }
    
    // 检查视频是否包含元数据
    static func hasMetadata(in videoURL: URL) async -> Bool {
        let asset = AVURLAsset(url: videoURL)
        let commonMetadata = (try? await asset.load(.commonMetadata)) ?? []
        let metadata = (try? await asset.load(.metadata)) ?? []
        return !commonMetadata.isEmpty || !metadata.isEmpty
    }
    
    // 检查是否包含创建时间
    static func hasCreationDate(in videoURL: URL) async -> Bool {
        return await extractCreationDate(from: videoURL) != nil
    }
}

// MARK: - EXIF 数据处理工具
class EXIFHelper {
    // 完整的图片元数据结构
    struct CompleteMetadata: Codable {
        // 基本信息
        let fileSize: Int64
        let creationDate: String?  // 🔑 从PHAsset获取的真实创建时间
        
        // 图片尺寸
        let pixelWidth: Int?
        let pixelHeight: Int?
        let orientation: Int?  // EXIF方向
        
        // 拍摄信息
        let dateTimeOriginal: String?  // EXIF中的拍摄时间
        let dateTimeDigitized: String?
        
        // GPS位置
        let gpsLatitude: Double?
        let gpsLongitude: Double?
        let gpsAltitude: Double?
        
        // 相机信息
        let make: String?  // 相机制造商
        let model: String?  // 相机型号
        let lensMake: String?
        let lensModel: String?
        
        // 拍摄参数
        let fNumber: Double?  // 光圈值
        let exposureTime: String?  // 曝光时间
        let iso: Int?  // ISO感光度
        let focalLength: Double?  // 焦距
        let flash: String?  // 闪光灯
        
        // 颜色空间和格式
        let colorSpace: String?
        let profileName: String?
        let dpiWidth: Int?
        let dpiHeight: Int?
        
        // 软件信息
        let software: String?
        
        // 完整EXIF数据
        let exifData: [String: String]?
    }
    
    // 提取完整的图片元数据
    static func extractCompleteMetadata(from imageData: Data, asset: PHAsset? = nil) -> CompleteMetadata {
        let fileSize = Int64(imageData.count)
        
        // 创建日期（优先使用PHAsset的creationDate）
        var creationDateString: String?
        if let assetCreationDate = asset?.creationDate {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            creationDateString = formatter.string(from: assetCreationDate)
        }
        
        // 提取EXIF数据
        guard let imageSource = CGImageSourceCreateWithData(imageData as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [String: Any] else {
            // 如果没有EXIF数据，返回基本信息
            return CompleteMetadata(
                fileSize: fileSize,
                creationDate: creationDateString,
                pixelWidth: nil,
                pixelHeight: nil,
                orientation: nil,
                dateTimeOriginal: nil,
                dateTimeDigitized: nil,
                gpsLatitude: nil,
                gpsLongitude: nil,
                gpsAltitude: nil,
                make: nil,
                model: nil,
                lensMake: nil,
                lensModel: nil,
                fNumber: nil,
                exposureTime: nil,
                iso: nil,
                focalLength: nil,
                flash: nil,
                colorSpace: nil,
                profileName: nil,
                dpiWidth: nil,
                dpiHeight: nil,
                software: nil,
                exifData: nil
            )
        }
        
        // 图片尺寸
        let pixelWidth = properties[kCGImagePropertyPixelWidth as String] as? Int
        let pixelHeight = properties[kCGImagePropertyPixelHeight as String] as? Int
        let orientation = properties[kCGImagePropertyOrientation as String] as? Int
        
        // DPI
        let dpiWidth = properties[kCGImagePropertyDPIWidth as String] as? Int
        let dpiHeight = properties[kCGImagePropertyDPIHeight as String] as? Int
        
        // 颜色空间
        let colorSpace = properties[kCGImagePropertyColorModel as String] as? String
        let profileName = properties[kCGImagePropertyProfileName as String] as? String
        
        // EXIF字典
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any]
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        let gps = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any]
        
        // 拍摄时间
        var dateTimeOriginal: String?
        var dateTimeDigitized: String?
        if let exif = exif {
            dateTimeOriginal = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String
            dateTimeDigitized = exif[kCGImagePropertyExifDateTimeDigitized as String] as? String
        }
        
        // GPS位置
        var gpsLatitude: Double?
        var gpsLongitude: Double?
        var gpsAltitude: Double?
        if let gps = gps {
            if let lat = gps[kCGImagePropertyGPSLatitude as String] as? Double,
               let latRef = gps[kCGImagePropertyGPSLatitudeRef as String] as? String {
                gpsLatitude = latRef == "N" ? lat : -lat
            }
            if let lon = gps[kCGImagePropertyGPSLongitude as String] as? Double,
               let lonRef = gps[kCGImagePropertyGPSLongitudeRef as String] as? String {
                gpsLongitude = lonRef == "E" ? lon : -lon
            }
            gpsAltitude = gps[kCGImagePropertyGPSAltitude as String] as? Double
        }
        
        // 相机信息
        var make: String?
        var model: String?
        var lensMake: String?
        var lensModel: String?
        var software: String?
        
        if let tiff = tiff {
            make = tiff[kCGImagePropertyTIFFMake as String] as? String
            model = tiff[kCGImagePropertyTIFFModel as String] as? String
            software = tiff[kCGImagePropertyTIFFSoftware as String] as? String
        }
        
        if let exif = exif {
            lensMake = exif[kCGImagePropertyExifLensMake as String] as? String
            lensModel = exif[kCGImagePropertyExifLensModel as String] as? String
        }
        
        // 拍摄参数
        var fNumber: Double?
        var exposureTime: String?
        var iso: Int?
        var focalLength: Double?
        var flash: String?
        
        if let exif = exif {
            fNumber = exif[kCGImagePropertyExifFNumber as String] as? Double
            
            if let expTime = exif[kCGImagePropertyExifExposureTime as String] as? Double {
                if expTime < 1 {
                    exposureTime = "1/\(Int(1/expTime))"
                } else {
                    exposureTime = "\(expTime)s"
                }
            }
            
            if let isoArray = exif[kCGImagePropertyExifISOSpeedRatings as String] as? [Int], let firstISO = isoArray.first {
                iso = firstISO
            }
            
            focalLength = exif[kCGImagePropertyExifFocalLength as String] as? Double
            
            if let flashValue = exif[kCGImagePropertyExifFlash as String] as? Int {
                flash = flashValue == 0 ? "No Flash" : "Flash"
            }
        }
        
        // 转换完整EXIF为可序列化的字典
        var exifDict: [String: String] = [:]
        
        func addToDict(_ dict: [String: Any], prefix: String = "") {
            for (key, value) in dict {
                let fullKey = prefix.isEmpty ? key : "\(prefix).\(key)"
                if let stringValue = value as? String {
                    exifDict[fullKey] = stringValue
                } else if let numberValue = value as? NSNumber {
                    exifDict[fullKey] = numberValue.description
                } else if let arrayValue = value as? [Any] {
                    exifDict[fullKey] = "\(arrayValue)"
                }
            }
        }
        
        if let exif = exif {
            addToDict(exif, prefix: "EXIF")
        }
        if let tiff = tiff {
            addToDict(tiff, prefix: "TIFF")
        }
        if let gps = gps {
            addToDict(gps, prefix: "GPS")
        }
        
        return CompleteMetadata(
            fileSize: fileSize,
            creationDate: creationDateString,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            orientation: orientation,
            dateTimeOriginal: dateTimeOriginal,
            dateTimeDigitized: dateTimeDigitized,
            gpsLatitude: gpsLatitude,
            gpsLongitude: gpsLongitude,
            gpsAltitude: gpsAltitude,
            make: make,
            model: model,
            lensMake: lensMake,
            lensModel: lensModel,
            fNumber: fNumber,
            exposureTime: exposureTime,
            iso: iso,
            focalLength: focalLength,
            flash: flash,
            colorSpace: colorSpace,
            profileName: profileName,
            dpiWidth: dpiWidth,
            dpiHeight: dpiHeight,
            software: software,
            exifData: exifDict.isEmpty ? nil : exifDict
        )
    }
    
    // 从图片数据中提取EXIF信息
    static func extractEXIFData(from imageData: Data) -> [String: Any]? {
        guard let imageSource = CGImageSourceCreateWithData(imageData as CFData, nil) else {
            print("❌ 无法创建图片源")
            return nil
        }
        
        guard let imageProperties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [String: Any] else {
            print("❌ 无法读取图片属性")
            return nil
        }
        
        return imageProperties
    }
    
    // 提取拍摄时间
    static func extractDateTime(from exifData: [String: Any]) -> String? {
        // 优先从EXIF字典中获取
        if let exif = exifData[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            // DateTimeOriginal: 原始拍摄时间
            if let dateTime = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String {
                return dateTime
            }
            // DateTime: 文件修改时间
            if let dateTime = exif[kCGImagePropertyExifDateTimeDigitized as String] as? String {
                return dateTime
            }
        }
        
        // 从TIFF字典获取
        if let tiff = exifData[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            if let dateTime = tiff[kCGImagePropertyTIFFDateTime as String] as? String {
                return dateTime
            }
        }
        
        return nil
    }
    
    // 提取GPS位置信息
    static func extractGPSInfo(from exifData: [String: Any]) -> (latitude: Double, longitude: Double)? {
        guard let gps = exifData[kCGImagePropertyGPSDictionary as String] as? [String: Any] else {
            return nil
        }
        
        guard let latitude = gps[kCGImagePropertyGPSLatitude as String] as? Double,
              let latitudeRef = gps[kCGImagePropertyGPSLatitudeRef as String] as? String,
              let longitude = gps[kCGImagePropertyGPSLongitude as String] as? Double,
              let longitudeRef = gps[kCGImagePropertyGPSLongitudeRef as String] as? String else {
            return nil
        }
        
        let lat = latitudeRef == "N" ? latitude : -latitude
        let lon = longitudeRef == "E" ? longitude : -longitude
        
        return (lat, lon)
    }
    
    // 提取相机信息
    static func extractCameraInfo(from exifData: [String: Any]) -> (make: String?, model: String?)? {
        guard let tiff = exifData[kCGImagePropertyTIFFDictionary as String] as? [String: Any] else {
            return nil
        }
        
        let make = tiff[kCGImagePropertyTIFFMake as String] as? String
        let model = tiff[kCGImagePropertyTIFFModel as String] as? String
        
        return (make, model)
    }
    
    // 打印EXIF信息（用于调试）
    static func printEXIFInfo(from imageData: Data) {
        guard let exifData = extractEXIFData(from: imageData) else {
            print("⚠️ 图片不包含EXIF数据")
            return
        }
        
        print("📸 EXIF数据信息:")
        
        // 拍摄时间
        if let dateTime = extractDateTime(from: exifData) {
            print("   📅 拍摄时间: \(dateTime)")
        }
        
        // GPS位置
        if let gps = extractGPSInfo(from: exifData) {
            print("   📍 GPS位置: 纬度 \(gps.latitude), 经度 \(gps.longitude)")
        }
        
        // 相机信息
        if let camera = extractCameraInfo(from: exifData) {
            if let make = camera.make {
                print("   📷 相机品牌: \(make)")
            }
            if let model = camera.model {
                print("   📷 相机型号: \(model)")
            }
        }
        
        // 图片尺寸
        if let width = exifData[kCGImagePropertyPixelWidth as String] as? Int,
           let height = exifData[kCGImagePropertyPixelHeight as String] as? Int {
            print("   📐 图片尺寸: \(width) x \(height)")
        }
        
        // 方向
        if let orientation = exifData[kCGImagePropertyOrientation as String] as? Int {
            print("   🔄 方向: \(orientation)")
        }
    }
    
    // 检查数据是否包含EXIF
    static func hasEXIFData(in imageData: Data) -> Bool {
        return extractEXIFData(from: imageData) != nil
    }
}

// MARK: - Live Photo 完整元数据结构
struct LivePhotoCompleteMetadata: Codable {
    let imageMetadata: EXIFHelper.CompleteMetadata
    let videoMetadata: VideoMetadataHelper.CompleteMetadata
}

// MARK: - 上传进度代理
class UploadDelegate: NSObject, URLSessionTaskDelegate {
    var progressHandler: ((Double, Int64, Int64, Double) -> Void)?
    var startTime: Date?
    
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        if startTime == nil {
            startTime = Date()
        }
        
        let progress = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        let elapsedTime = Date().timeIntervalSince(startTime ?? Date())
        
        DispatchQueue.main.async {
            self.progressHandler?(progress, totalBytesSent, totalBytesExpectedToSend, elapsedTime)
        }
    }
}

// MARK: - 流式上传 MultipartForm 输入流（支持元数据）
class MultipartFormInputStream: InputStream {
    private enum StreamState {
        case notOpen
        case header
        case fileData
        case metadataHeader
        case metadataData
        case footer
        case closed
    }
    
    private var state: StreamState = .notOpen
    private let fileURL: URL
    private let boundary: String
    private let filename: String
    private let contentType: String
    private let metadata: Data?  // 🔑 新增：元数据JSON
    
    private var headerData: Data?
    private var metadataHeaderData: Data?
    private var footerData: Data?
    private var fileInputStream: InputStream?
    
    private var headerPosition = 0
    private var metadataHeaderPosition = 0
    private var metadataDataPosition = 0
    private var footerPosition = 0
    
    private var _streamStatus: Stream.Status = .notOpen
    private var _streamError: Error?
    
    // 计算总长度
    private(set) var totalLength: Int64 = 0
    
    init(fileURL: URL, boundary: String, filename: String, contentType: String, metadata: Data? = nil) {
        self.fileURL = fileURL
        self.boundary = boundary
        self.filename = filename
        self.contentType = contentType
        self.metadata = metadata
        
        super.init(data: Data())
        
        // 准备文件头部数据
        var header = ""
        header += "--\(boundary)\r\n"
        header += "Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n"
        header += "Content-Type: \(contentType)\r\n\r\n"
        self.headerData = header.data(using: .utf8)
        
        // 准备元数据头部（如果有元数据）
        if metadata != nil {
            var metadataHeader = "\r\n"
            metadataHeader += "--\(boundary)\r\n"
            metadataHeader += "Content-Disposition: form-data; name=\"metadata\"\r\n"
            metadataHeader += "Content-Type: application/json\r\n\r\n"
            self.metadataHeaderData = metadataHeader.data(using: .utf8)
        }
        
        // 准备尾部数据
        let footer = "\r\n--\(boundary)--\r\n"
        self.footerData = footer.data(using: .utf8)
        
        // 计算总长度
        if let headerData = self.headerData,
           let footerData = self.footerData,
           let fileSize = try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int64 {
            var length = Int64(headerData.count) + fileSize + Int64(footerData.count)
            
            // 如果有元数据，加上元数据的长度
            if let metadataHeaderData = self.metadataHeaderData,
               let metadata = self.metadata {
                length += Int64(metadataHeaderData.count) + Int64(metadata.count)
            }
            
            self.totalLength = length
        }
    }
    
    override func open() {
        guard state == .notOpen else { return }
        state = .header
        _streamStatus = .open
    }
    
    override func close() {
        fileInputStream?.close()
        fileInputStream = nil
        state = .closed
        _streamStatus = .closed
    }
    
    override func read(_ buffer: UnsafeMutablePointer<UInt8>, maxLength: Int) -> Int {
        guard _streamStatus == .open else { return -1 }
        
        var totalBytesRead = 0
        var remainingLength = maxLength
        
        // 读取头部数据
        if state == .header, let headerData = headerData {
            let bytesToRead = min(remainingLength, headerData.count - headerPosition)
            if bytesToRead > 0 {
                headerData.copyBytes(to: buffer, from: headerPosition..<(headerPosition + bytesToRead))
                headerPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if headerPosition >= headerData.count {
                    // 头部读取完成，开始读取文件
                    state = .fileData
                    headerPosition = 0
                    
                    // 打开文件输入流
                    fileInputStream = InputStream(url: fileURL)
                    fileInputStream?.open()
                }
            }
        }
        
        // 读取文件数据（分块读取，避免一次性加载整个文件）
        if state == .fileData, let fileInputStream = fileInputStream, remainingLength > 0 {
            let bytesRead = fileInputStream.read(buffer.advanced(by: totalBytesRead), maxLength: remainingLength)
            
            if bytesRead > 0 {
                totalBytesRead += bytesRead
                remainingLength -= bytesRead
            } else if bytesRead == 0 {
                // 文件读取完成
                fileInputStream.close()
                self.fileInputStream = nil
                
                // 如果有元数据，继续读取元数据，否则读取尾部
                if metadataHeaderData != nil {
                    state = .metadataHeader
                } else {
                    state = .footer
                }
            } else {
                // 读取错误
                _streamError = fileInputStream.streamError
                return -1
            }
        }
        
        // 读取元数据头部
        if state == .metadataHeader, let metadataHeaderData = metadataHeaderData, remainingLength > 0 {
            let bytesToRead = min(remainingLength, metadataHeaderData.count - metadataHeaderPosition)
            if bytesToRead > 0 {
                metadataHeaderData.copyBytes(to: buffer.advanced(by: totalBytesRead), from: metadataHeaderPosition..<(metadataHeaderPosition + bytesToRead))
                metadataHeaderPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if metadataHeaderPosition >= metadataHeaderData.count {
                    state = .metadataData
                }
            }
        }
        
        // 读取元数据内容
        if state == .metadataData, let metadata = metadata, remainingLength > 0 {
            let bytesToRead = min(remainingLength, metadata.count - metadataDataPosition)
            if bytesToRead > 0 {
                metadata.copyBytes(to: buffer.advanced(by: totalBytesRead), from: metadataDataPosition..<(metadataDataPosition + bytesToRead))
                metadataDataPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if metadataDataPosition >= metadata.count {
                    state = .footer
                }
            }
        }
        
        // 读取尾部数据
        if state == .footer, let footerData = footerData, remainingLength > 0 {
            let bytesToRead = min(remainingLength, footerData.count - footerPosition)
            if bytesToRead > 0 {
                footerData.copyBytes(to: buffer.advanced(by: totalBytesRead), from: footerPosition..<(footerPosition + bytesToRead))
                footerPosition += bytesToRead
                totalBytesRead += bytesToRead
                
                if footerPosition >= footerData.count {
                    // 所有数据读取完成
                    state = .closed
                    _streamStatus = .atEnd
                }
            }
        }
        
        return totalBytesRead
    }
    
    override func getBuffer(_ buffer: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>, length len: UnsafeMutablePointer<Int>) -> Bool {
        return false
    }
    
    override var hasBytesAvailable: Bool {
        return _streamStatus == .open && state != .closed
    }
    
    override var streamStatus: Stream.Status {
        return _streamStatus
    }
    
    override var streamError: Error? {
        return _streamError
    }
    
    // MARK: - Stream 抽象方法实现（必需）
    private weak var _delegate: StreamDelegate?
    
    override var delegate: StreamDelegate? {
        get {
            return _delegate
        }
        set {
            _delegate = newValue
        }
    }
    
    override func schedule(in aRunLoop: RunLoop, forMode mode: RunLoop.Mode) {
        // 流式上传通常由 URLSession 管理，不需要手动调度到 RunLoop
    }
    
    override func remove(from aRunLoop: RunLoop, forMode mode: RunLoop.Mode) {
        // 流式上传通常由 URLSession 管理，不需要手动从 RunLoop 移除
    }
    
    override func property(forKey key: Stream.PropertyKey) -> Any? {
        return nil
    }
    
    override func setProperty(_ property: Any?, forKey key: Stream.PropertyKey) -> Bool {
        return false
    }
}

// MARK: - 图片上传输入流（支持图片Data + 元数据JSON）
class ImageMultipartInputStream: InputStream {
    private enum StreamState {
        case notOpen
        case imageHeader
        case imageData
        case metadataHeader
        case metadataData
        case footer
        case closed
    }
    
    private var state: StreamState = .notOpen
    private let imageData: Data
    private let metadata: Data?
    private let boundary: String
    private let filename: String
    private let contentType: String
    
    private var imageHeaderData: Data?
    private var metadataHeaderData: Data?
    private var footerData: Data?
    
    private var imageHeaderPosition = 0
    private var imageDataPosition = 0
    private var metadataHeaderPosition = 0
    private var metadataDataPosition = 0
    private var footerPosition = 0
    
    private var _streamStatus: Stream.Status = .notOpen
    private var _streamError: Error?
    
    // 计算总长度
    private(set) var totalLength: Int64 = 0
    
    init(imageData: Data, boundary: String, filename: String, contentType: String, metadata: Data? = nil) {
        self.imageData = imageData
        self.boundary = boundary
        self.filename = filename
        self.contentType = contentType
        self.metadata = metadata
        
        super.init(data: Data())
        
        // 准备图片头部
        var imageHeader = ""
        imageHeader += "--\(boundary)\r\n"
        imageHeader += "Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n"
        imageHeader += "Content-Type: \(contentType)\r\n\r\n"
        self.imageHeaderData = imageHeader.data(using: .utf8)
        
        // 准备元数据头部（如果有）
        if metadata != nil {
            var metadataHeader = "\r\n"
            metadataHeader += "--\(boundary)\r\n"
            metadataHeader += "Content-Disposition: form-data; name=\"metadata\"\r\n"
            metadataHeader += "Content-Type: application/json\r\n\r\n"
            self.metadataHeaderData = metadataHeader.data(using: .utf8)
        }
        
        // 准备尾部
        let footer = "\r\n--\(boundary)--\r\n"
        self.footerData = footer.data(using: .utf8)
        
        // 计算总长度
        if let imageHeaderData = self.imageHeaderData,
           let footerData = self.footerData {
            var length = Int64(imageHeaderData.count) + Int64(imageData.count) + Int64(footerData.count)
            
            if let metadataHeaderData = self.metadataHeaderData,
               let metadata = self.metadata {
                length += Int64(metadataHeaderData.count) + Int64(metadata.count)
            }
            
            self.totalLength = length
        }
    }
    
    override func open() {
        guard state == .notOpen else { return }
        state = .imageHeader
        _streamStatus = .open
    }
    
    override func close() {
        state = .closed
        _streamStatus = .closed
    }
    
    override func read(_ buffer: UnsafeMutablePointer<UInt8>, maxLength: Int) -> Int {
        guard _streamStatus == .open else { return -1 }
        
        var totalBytesRead = 0
        var remainingLength = maxLength
        
        // 读取图片头部
        if state == .imageHeader, let imageHeaderData = imageHeaderData {
            let bytesToRead = min(remainingLength, imageHeaderData.count - imageHeaderPosition)
            if bytesToRead > 0 {
                imageHeaderData.copyBytes(to: buffer, from: imageHeaderPosition..<(imageHeaderPosition + bytesToRead))
                imageHeaderPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if imageHeaderPosition >= imageHeaderData.count {
                    state = .imageData
                }
            }
        }
        
        // 读取图片数据
        if state == .imageData, remainingLength > 0 {
            let bytesToRead = min(remainingLength, imageData.count - imageDataPosition)
            if bytesToRead > 0 {
                imageData.copyBytes(to: buffer.advanced(by: totalBytesRead), from: imageDataPosition..<(imageDataPosition + bytesToRead))
                imageDataPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if imageDataPosition >= imageData.count {
                    // 图片读取完成，判断是否有元数据
                    if metadataHeaderData != nil {
                        state = .metadataHeader
                    } else {
                        state = .footer
                    }
                }
            }
        }
        
        // 读取元数据头部
        if state == .metadataHeader, let metadataHeaderData = metadataHeaderData, remainingLength > 0 {
            let bytesToRead = min(remainingLength, metadataHeaderData.count - metadataHeaderPosition)
            if bytesToRead > 0 {
                metadataHeaderData.copyBytes(to: buffer.advanced(by: totalBytesRead), from: metadataHeaderPosition..<(metadataHeaderPosition + bytesToRead))
                metadataHeaderPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if metadataHeaderPosition >= metadataHeaderData.count {
                    state = .metadataData
                }
            }
        }
        
        // 读取元数据内容
        if state == .metadataData, let metadata = metadata, remainingLength > 0 {
            let bytesToRead = min(remainingLength, metadata.count - metadataDataPosition)
            if bytesToRead > 0 {
                metadata.copyBytes(to: buffer.advanced(by: totalBytesRead), from: metadataDataPosition..<(metadataDataPosition + bytesToRead))
                metadataDataPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if metadataDataPosition >= metadata.count {
                    state = .footer
                }
            }
        }
        
        // 读取尾部
        if state == .footer, let footerData = footerData, remainingLength > 0 {
            let bytesToRead = min(remainingLength, footerData.count - footerPosition)
            if bytesToRead > 0 {
                footerData.copyBytes(to: buffer.advanced(by: totalBytesRead), from: footerPosition..<(footerPosition + bytesToRead))
                footerPosition += bytesToRead
                totalBytesRead += bytesToRead
                
                if footerPosition >= footerData.count {
                    state = .closed
                    _streamStatus = .atEnd
                }
            }
        }
        
        return totalBytesRead
    }
    
    override func getBuffer(_ buffer: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>, length len: UnsafeMutablePointer<Int>) -> Bool {
        return false
    }
    
    override var hasBytesAvailable: Bool {
        return _streamStatus == .open && state != .closed
    }
    
    override var streamStatus: Stream.Status {
        return _streamStatus
    }
    
    override var streamError: Error? {
        return _streamError
    }
    
    // MARK: - Stream 抽象方法实现（必需）
    private weak var _delegate: StreamDelegate?
    
    override var delegate: StreamDelegate? {
        get {
            return _delegate
        }
        set {
            _delegate = newValue
        }
    }
    
    override func schedule(in aRunLoop: RunLoop, forMode mode: RunLoop.Mode) {
        // 由 URLSession 管理
    }
    
    override func remove(from aRunLoop: RunLoop, forMode mode: RunLoop.Mode) {
        // 由 URLSession 管理
    }
    
    override func property(forKey key: Stream.PropertyKey) -> Any? {
        return nil
    }
    
    override func setProperty(_ property: Any?, forKey key: Stream.PropertyKey) -> Bool {
        return false
    }
}

// MARK: - Live Photo 流式上传输入流（支持图片Data + 视频文件URL + 元数据）
class LivePhotoMultipartInputStream: InputStream {
    private enum StreamState {
        case notOpen
        case imageHeader
        case imageData
        case videoHeader
        case videoData
        case typeField
        case metadataHeader
        case metadataData
        case footer
        case closed
    }
    
    private var state: StreamState = .notOpen
    private let imageData: Data
    private let videoURL: URL
    private let boundary: String
    private let imageFileName: String
    private let videoFileName: String
    private let metadata: Data?  // 🔑 新增：元数据JSON
    
    private var imageHeaderData: Data?
    private var videoHeaderData: Data?
    private var typeFieldData: Data?
    private var metadataHeaderData: Data?
    private var footerData: Data?
    private var videoInputStream: InputStream?
    
    private var imageHeaderPosition = 0
    private var imageDataPosition = 0
    private var videoHeaderPosition = 0
    private var typeFieldPosition = 0
    private var metadataHeaderPosition = 0
    private var metadataDataPosition = 0
    private var footerPosition = 0
    
    private var _streamStatus: Stream.Status = .notOpen
    private var _streamError: Error?
    
    // 计算总长度
    private(set) var totalLength: Int64 = 0
    
    init(imageData: Data, videoURL: URL, boundary: String, imageFileName: String, videoFileName: String, metadata: Data? = nil) {
        self.imageData = imageData
        self.videoURL = videoURL
        self.boundary = boundary
        self.imageFileName = imageFileName
        self.videoFileName = videoFileName
        self.metadata = metadata
        
        super.init(data: Data())
        
        // 准备图片部分头部
        var imageHeader = ""
        imageHeader += "--\(boundary)\r\n"
        imageHeader += "Content-Disposition: form-data; name=\"image\"; filename=\"\(imageFileName)\"\r\n"
        imageHeader += "Content-Type: image/heic\r\n\r\n"
        self.imageHeaderData = imageHeader.data(using: .utf8)
        
        // 准备视频部分头部
        var videoHeader = "\r\n"
        videoHeader += "--\(boundary)\r\n"
        videoHeader += "Content-Disposition: form-data; name=\"video\"; filename=\"\(videoFileName)\"\r\n"
        videoHeader += "Content-Type: video/quicktime\r\n\r\n"
        self.videoHeaderData = videoHeader.data(using: .utf8)
        
        // 准备类型字段
        var typeField = "\r\n"
        typeField += "--\(boundary)\r\n"
        typeField += "Content-Disposition: form-data; name=\"type\"\r\n\r\n"
        typeField += "livephoto\r\n"
        self.typeFieldData = typeField.data(using: .utf8)
        
        // 准备元数据头部（如果有）
        if metadata != nil {
            var metadataHeader = "\r\n"
            metadataHeader += "--\(boundary)\r\n"
            metadataHeader += "Content-Disposition: form-data; name=\"metadata\"\r\n"
            metadataHeader += "Content-Type: application/json\r\n\r\n"
            self.metadataHeaderData = metadataHeader.data(using: .utf8)
        }
        
        // 准备尾部数据
        let footer = "\r\n--\(boundary)--\r\n"
        self.footerData = footer.data(using: .utf8)
        
        // 计算总长度
        if let imageHeaderData = self.imageHeaderData,
           let videoHeaderData = self.videoHeaderData,
           let typeFieldData = self.typeFieldData,
           let footerData = self.footerData,
           let videoSize = try? FileManager.default.attributesOfItem(atPath: videoURL.path)[.size] as? Int64 {
            var length = Int64(imageHeaderData.count) + 
                        Int64(imageData.count) + 
                        Int64(videoHeaderData.count) + 
                        videoSize + 
                        Int64(typeFieldData.count) + 
                        Int64(footerData.count)
            
            // 如果有元数据，加上元数据的长度
            if let metadataHeaderData = self.metadataHeaderData,
               let metadata = self.metadata {
                length += Int64(metadataHeaderData.count) + Int64(metadata.count)
            }
            
            self.totalLength = length
        }
    }
    
    override func open() {
        guard state == .notOpen else { return }
        state = .imageHeader
        _streamStatus = .open
    }
    
    override func close() {
        videoInputStream?.close()
        videoInputStream = nil
        state = .closed
        _streamStatus = .closed
    }
    
    override func read(_ buffer: UnsafeMutablePointer<UInt8>, maxLength: Int) -> Int {
        guard _streamStatus == .open else { return -1 }
        
        var totalBytesRead = 0
        var remainingLength = maxLength
        
        // 读取图片头部
        if state == .imageHeader, let imageHeaderData = imageHeaderData {
            let bytesToRead = min(remainingLength, imageHeaderData.count - imageHeaderPosition)
            if bytesToRead > 0 {
                imageHeaderData.copyBytes(to: buffer, from: imageHeaderPosition..<(imageHeaderPosition + bytesToRead))
                imageHeaderPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if imageHeaderPosition >= imageHeaderData.count {
                    state = .imageData
                }
            }
        }
        
        // 读取图片数据
        if state == .imageData, remainingLength > 0 {
            let bytesToRead = min(remainingLength, imageData.count - imageDataPosition)
            if bytesToRead > 0 {
                imageData.copyBytes(to: buffer.advanced(by: totalBytesRead), from: imageDataPosition..<(imageDataPosition + bytesToRead))
                imageDataPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if imageDataPosition >= imageData.count {
                    state = .videoHeader
                }
            }
        }
        
        // 读取视频头部
        if state == .videoHeader, let videoHeaderData = videoHeaderData, remainingLength > 0 {
            let bytesToRead = min(remainingLength, videoHeaderData.count - videoHeaderPosition)
            if bytesToRead > 0 {
                videoHeaderData.copyBytes(to: buffer.advanced(by: totalBytesRead), from: videoHeaderPosition..<(videoHeaderPosition + bytesToRead))
                videoHeaderPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if videoHeaderPosition >= videoHeaderData.count {
                    state = .videoData
                    // 打开视频文件输入流
                    videoInputStream = InputStream(url: videoURL)
                    videoInputStream?.open()
                }
            }
        }
        
        // 读取视频数据（流式读取）
        if state == .videoData, let videoInputStream = videoInputStream, remainingLength > 0 {
            let bytesRead = videoInputStream.read(buffer.advanced(by: totalBytesRead), maxLength: remainingLength)
            
            if bytesRead > 0 {
                totalBytesRead += bytesRead
                remainingLength -= bytesRead
            } else if bytesRead == 0 {
                // 视频读取完成
                videoInputStream.close()
                self.videoInputStream = nil
                state = .typeField
            } else {
                // 读取错误
                _streamError = videoInputStream.streamError
                return -1
            }
        }
        
        // 读取类型字段
        if state == .typeField, let typeFieldData = typeFieldData, remainingLength > 0 {
            let bytesToRead = min(remainingLength, typeFieldData.count - typeFieldPosition)
            if bytesToRead > 0 {
                typeFieldData.copyBytes(to: buffer.advanced(by: totalBytesRead), from: typeFieldPosition..<(typeFieldPosition + bytesToRead))
                typeFieldPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if typeFieldPosition >= typeFieldData.count {
                    // 如果有元数据，继续读取元数据，否则读取尾部
                    if metadataHeaderData != nil {
                        state = .metadataHeader
                    } else {
                        state = .footer
                    }
                }
            }
        }
        
        // 读取元数据头部
        if state == .metadataHeader, let metadataHeaderData = metadataHeaderData, remainingLength > 0 {
            let bytesToRead = min(remainingLength, metadataHeaderData.count - metadataHeaderPosition)
            if bytesToRead > 0 {
                metadataHeaderData.copyBytes(to: buffer.advanced(by: totalBytesRead), from: metadataHeaderPosition..<(metadataHeaderPosition + bytesToRead))
                metadataHeaderPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if metadataHeaderPosition >= metadataHeaderData.count {
                    state = .metadataData
                }
            }
        }
        
        // 读取元数据内容
        if state == .metadataData, let metadata = metadata, remainingLength > 0 {
            let bytesToRead = min(remainingLength, metadata.count - metadataDataPosition)
            if bytesToRead > 0 {
                metadata.copyBytes(to: buffer.advanced(by: totalBytesRead), from: metadataDataPosition..<(metadataDataPosition + bytesToRead))
                metadataDataPosition += bytesToRead
                totalBytesRead += bytesToRead
                remainingLength -= bytesToRead
                
                if metadataDataPosition >= metadata.count {
                    state = .footer
                }
            }
        }
        
        // 读取尾部
        if state == .footer, let footerData = footerData, remainingLength > 0 {
            let bytesToRead = min(remainingLength, footerData.count - footerPosition)
            if bytesToRead > 0 {
                footerData.copyBytes(to: buffer.advanced(by: totalBytesRead), from: footerPosition..<(footerPosition + bytesToRead))
                footerPosition += bytesToRead
                totalBytesRead += bytesToRead
                
                if footerPosition >= footerData.count {
                    state = .closed
                    _streamStatus = .atEnd
                }
            }
        }
        
        return totalBytesRead
    }
    
    override func getBuffer(_ buffer: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>, length len: UnsafeMutablePointer<Int>) -> Bool {
        return false
    }
    
    override var hasBytesAvailable: Bool {
        return _streamStatus == .open && state != .closed
    }
    
    override var streamStatus: Stream.Status {
        return _streamStatus
    }
    
    override var streamError: Error? {
        return _streamError
    }
    
    // MARK: - Stream 抽象方法实现（必需）
    private weak var _delegate: StreamDelegate?
    
    override var delegate: StreamDelegate? {
        get {
            return _delegate
        }
        set {
            _delegate = newValue
        }
    }
    
    override func schedule(in aRunLoop: RunLoop, forMode mode: RunLoop.Mode) {
        // 流式上传通常由 URLSession 管理，不需要手动调度到 RunLoop
    }
    
    override func remove(from aRunLoop: RunLoop, forMode mode: RunLoop.Mode) {
        // 流式上传通常由 URLSession 管理，不需要手动从 RunLoop 移除
    }
    
    override func property(forKey key: Stream.PropertyKey) -> Any? {
        return nil
    }
    
    override func setProperty(_ property: Any?, forKey key: Stream.PropertyKey) -> Bool {
        return false
    }
}

// MARK: - 正在加载的文件信息（用于内存监控）
struct LoadingFileInfo {
    let fileName: String
    let fileSize: Int64
    let fileType: String  // "图片"、"视频"、"Live Photo"
    let startTime: Date
    
    var formattedSize: String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: fileSize)
    }
    
    var loadingDuration: String {
        let duration = Date().timeIntervalSince(startTime)
        return String(format: "%.1f秒", duration)
    }
}

// MARK: - MediaItem 数据模型
struct MediaItem: Identifiable {
    let id = UUID()
    let type: MediaType
    var thumbnail: Image?
    var data: Data?
    var url: URL?
    var duration: Double?
    var uploadStatus: UploadStatus = .pending
    var uploadProgress: Double = 0
    
    // 文件信息
    var fileName: String = ""  // 原始文件名
    var fileSize: Int64 = 0  // 文件大小（字节）
    var creationDate: Date?  // 🔑 原始创建时间（从PHAsset获取，不是临时文件时间）
    
    // Live Photo 相关数据
    var livePhotoImageData: Data?
    var livePhotoVideoURL: URL?
    
    // 延迟加载相关（批量上传优化）
    var photoPickerItem: PhotosPickerItem?  // 保存原始 PhotosPickerItem，用于延迟加载完整数据
    var asset: PHAsset?  // 保存 PHAsset 引用，用于 Live Photo
    var isDataLoaded: Bool = false  // 标记是否已加载完整数据
    
    // 上传进度详情
    var uploadSpeed: String = ""
    var uploadedSize: String = ""
    var totalSize: String = ""
    var estimatedTimeRemaining: String = ""
    var elapsedTime: String = ""
    
    // 成功状态消息（用于区分"上传成功"和"文件已存在"）
    var successMessage: String = "上传成功"
    
    enum MediaType {
        case image
        case livePhoto
        case video
    }
    
    enum UploadStatus: Equatable {
        case pending
        case uploading
        case success
        case failed(String)
        
        // 自定义相等性比较
        static func == (lhs: UploadStatus, rhs: UploadStatus) -> Bool {
            switch (lhs, rhs) {
            case (.pending, .pending),
                 (.uploading, .uploading),
                 (.success, .success):
                return true
            case (.failed, .failed):
                return true
            default:
                return false
            }
        }
    }
}

struct ContentView: View {
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var selectedImage: Image?
    @State private var imageData: Data?
    @State private var uploadStatus: String = "未开始上传"
    
    // Live Photo 相关状态
    @State private var livePhoto: PHLivePhoto?
    @State private var isLivePhoto: Bool = false
    @State private var livePhotoVideoURL: URL?
    @State private var livePhotoImageData: Data?
    @State private var selectedAsset: PHAsset?  // 🔑 保存当前选中的 PHAsset
    
    // 视频相关状态
    @State private var isVideo: Bool = false
    @State private var videoURL: URL?
    @State private var videoThumbnail: Image?
    @State private var videoDuration: Double = 0
    
    // 上传进度相关状态
    @State private var uploadProgress: Double = 0
    @State private var uploadSpeed: String = ""
    @State private var uploadedSize: String = ""
    @State private var totalSize: String = ""
    @State private var estimatedTimeRemaining: String = ""
    @State private var elapsedTime: String = ""
    
    // iCloud 下载相关状态
    @State private var isDownloadingFromiCloud: Bool = false
    @State private var iCloudDownloadProgress: Double = 0
    
    // 批量上传相关状态
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var mediaItems: [MediaItem] = []
    @State private var isUploading: Bool = false
    @State private var showCustomPicker: Bool = false
    @State private var uploadedCount: Int = 0
    @State private var totalCount: Int = 0
    @State private var successCount: Int = 0
    @State private var existingCount: Int = 0
    @State private var failedCount: Int = 0
    
    // 🔥 文件存在性缓存（避免重复检查）
    @State private var fileExistsCache: [String: Bool] = [:]
    
    // 📊 正在加载的文件监控（用于内存调试）
    @State private var loadingFiles: [String: LoadingFileInfo] = [:]  // key: fileName, value: 文件信息
    @State private var loadingFilesSnapshot: [LoadingFileInfo] = []  // UI 快照，定期更新以减少刷新
    @State private var lastUIUpdateTime: Date = Date()  // 上次 UI 更新时间
    
    // 加载状态
    @State private var isLoadingMedia: Bool = false
    @State private var loadingProgress: String = ""
    
    // 并发控制
    @State private var maxConcurrentUploads: Int = 5  // 最大并发上传数，可调整（激进优化：降低到3以防止内存溢出）
    
    // 🔑 缓存优化的图片管理器（比 PHImageManager.default() 更快）
    private let cachingImageManager = PHCachingImageManager()
    
    // 🔥 内存警告监听（已移除 init，改用 onAppear）
    
    // 服务器发现相关状态
    @StateObject private var serverDiscovery = ServerDiscoveryManager()
    @State private var selectedServer: ServerInfo?
    @State private var showServerSelection: Bool = false
    @State private var shouldStartUpload: Bool = false
    @State private var showToast: Bool = false
    @State private var toastMessage: String = ""
    @State private var showSettings: Bool = false
    
    // 服务器配置 - 可手动指定或通过服务器发现自动获取
    @State private var serverHost = ""  // 不再硬编码默认IP，避免网络切换后仍使用旧IP
    @State private var serverPort = "49153"  // 默认端口
    
    // 服务器上传接口URL（自动使用上面配置的IP和端口）
    private var serverURL: URL {
        guard !serverHost.isEmpty else {
            return URL(string: "http://localhost:49153/image/upload")! // 返回占位URL
        }
        return URL(string: "http://\(serverHost):\(serverPort)/image/upload")!
    }
    private var livePhotoUploadURL: URL {
        guard !serverHost.isEmpty else {
            return URL(string: "http://localhost:49153/image/upload-livephoto")!
        }
        return URL(string: "http://\(serverHost):\(serverPort)/image/upload-livephoto")!
    }
    private var videoUploadURL: URL {
        guard !serverHost.isEmpty else {
            return URL(string: "http://localhost:49153/image/upload-video")!
        }
        return URL(string: "http://\(serverHost):\(serverPort)/image/upload-video")!
    }
//    private var videoUploadURL: URL {
//        guard !serverHost.isEmpty else {
//            return URL(string: "http://localhost:49153/image/upload-video-streaming")!
//        }
//        return URL(string: "http://\(serverHost):\(serverPort)/image/upload-video-streaming")!
//    }
    //upload-video-streaming
    private var checkFileExistsURL: URL {
        guard !serverHost.isEmpty else {
            return URL(string: "http://localhost:49153/image/check-exists")!
        }
        return URL(string: "http://\(serverHost):\(serverPort)/image/check-exists")!
    }
    
    // 检查服务器是否已配置
    private var isServerConfigured: Bool {
        !serverHost.isEmpty && !serverPort.isEmpty
    }
    
    var body: some View {
        NavigationStack {
            VStack {
                batchUploadView
            }
            .padding()
            .navigationTitle("照片上传")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: {
                        showSettings = true
                    }) {
                        Image(systemName: "gearshape")
                            .imageScale(.large)
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            // 🔥 监听内存警告
            handleMemoryWarning()
        }
        .sheet(isPresented: $showServerSelection) {
            ServerSelectionView(
                serverDiscovery: serverDiscovery,
                selectedServer: $selectedServer,
                serverHost: $serverHost,
                serverPort: $serverPort,
                isPresented: $showServerSelection,
                shouldStartUpload: $shouldStartUpload,
                showToast: $showToast,
                toastMessage: $toastMessage
            )
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(
                maxConcurrentUploads: $maxConcurrentUploads,
                isPresented: $showSettings
            )
        }
        .onChange(of: shouldStartUpload) { newValue in
            if newValue {
                // 服务器选择完成，开始上传
                shouldStartUpload = false  // 重置标志
                Task {
                    await batchUpload()
                }
            }
        }
        .overlay(
            // Toast 提示
            VStack {
                if showToast {
                    VStack(spacing: 8) {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.title2)
                            Text(toastMessage)
                                .font(.body)
                                .fontWeight(.medium)
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(Color.green.opacity(0.9))
                        .cornerRadius(12)
                        .shadow(radius: 10)
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onAppear {
                        // 2秒后自动隐藏
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                            withAnimation {
                                showToast = false
                            }
                        }
                    }
                    .padding(.top, 50)
                }
                Spacer()
            }
            .animation(.spring(), value: showToast)
        )
    }
    
    // MARK: - 单个上传视图
    var singleUploadView: some View {
        VStack {
            // 显示选中的内容
            if isVideo, let videoURL = videoURL {
                // 显示视频
                VideoPlayerView(url: videoURL)
                    .frame(width: 300, height: 300)
                    .cornerRadius(10)
                
                HStack {
                    Text("🎬 视频")
                        .font(.caption)
                        .foregroundColor(.purple)
                    
                    if videoDuration > 0 {
                        Text("时长: \(String(format: "%.1f", videoDuration))秒")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
            } else if isLivePhoto, let livePhoto = livePhoto {
                // 显示 Live Photo
                LivePhotoView(livePhoto: livePhoto)
                    .frame(width: 300, height: 300)
                    .cornerRadius(10)
                
                Text("📸 Live Photo")
                    .font(.caption)
                    .foregroundColor(.blue)
            } else if let selectedImage = selectedImage {
                selectedImage
                    .resizable()
                    .scaledToFit()
                    .frame(width: 300, height: 300)
                
                Text("📷 静态照片")
                    .font(.caption)
                    .foregroundColor(.gray)
            } else {
                Image(systemName: "photo.on.rectangle.angled")
                    .imageScale(.large)
                    .foregroundStyle(.tint)
                Text("选择照片、Live Photo 或视频")
            }
            
            // 支持选择照片、Live Photo 和视频
            PhotosPicker("选择照片/Live Photo/视频", 
                        selection: $selectedPhotoItem,
                        matching: .any(of: [.images, .livePhotos, .videos]))
                .padding(.top)
            
            // 加载进度提示
            if isLoadingMedia {
                HStack(spacing: 8) {
                    ProgressView()
                        .scaleEffect(0.8)
                    Text(loadingProgress)
                        .font(.caption)
                        .foregroundColor(.blue)
                }
                .padding(.top, 8)
                .padding(.horizontal)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Color.blue.opacity(0.1))
                .cornerRadius(8)
            }
            
            // 上传按钮区域
            VStack(spacing: 10) {
                // 第一行：基础上传按钮
                HStack(spacing: 15) {
                    // 根据媒体类型显示不同的上传按钮
                    if isVideo {
                        Button("上传视频") {
                            uploadStatus = "开始上传视频..."
                            Task {
                                await uploadVideo()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.purple)
                        .disabled(videoURL == nil)
                    } else {
            Button("上传图片") {
                if let data = imageData {
                                uploadStatus = "开始上传图片..."
                    Task {
                        await uploadImage(imageData: data)
                    }
                } else {
                    uploadStatus = "请先选择一张图片"
                }
            }
            .buttonStyle(.borderedProminent)
                        .disabled(imageData == nil)
                        
                        // 如果是 Live Photo，显示上传动图按钮
                        if isLivePhoto {
                            Button("上传动图") {
                                uploadStatus = "开始上传动图..."
                                Task {
                                    await uploadLivePhotoVideo()
                                }
                            }
                            .buttonStyle(.bordered)
                            .disabled(livePhotoVideoURL == nil)
                        }
                    }
                }
                
                // 第二行：Live Photo 完整上传按钮
                if isLivePhoto {
                    Button("上传完整Live Photo（图+视频）") {
                        uploadStatus = "开始上传完整Live Photo..."
                        Task {
                            await uploadCompleteLivePhoto()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .disabled(imageData == nil || livePhotoVideoURL == nil)
                }
            }
            .padding()
            
            Text(uploadStatus)
                .padding()
                .multilineTextAlignment(.center)
            
            // iCloud 下载进度显示
            if isDownloadingFromiCloud {
                VStack(spacing: 8) {
                    HStack {
                        ProgressView()
                            .scaleEffect(0.8)
                        Text("正在从 iCloud 下载...")
                            .font(.caption)
                            .foregroundColor(.blue)
                    }
                    
                    if iCloudDownloadProgress > 0 {
                        ProgressView(value: iCloudDownloadProgress)
                            .progressViewStyle(LinearProgressViewStyle())
                            .padding(.horizontal)
                        
                        Text("下载进度: \(Int(iCloudDownloadProgress * 100))%")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
        }
        .padding()
                .background(Color.blue.opacity(0.1))
                .cornerRadius(10)
                .padding(.horizontal)
            }
            
            // 上传进度显示
            if uploadProgress > 0 && uploadProgress < 1 {
                VStack(spacing: 8) {
                    ProgressView(value: uploadProgress)
                        .progressViewStyle(LinearProgressViewStyle())
                        .padding(.horizontal)
                    
                    HStack {
                        Text("进度: \(Int(uploadProgress * 100))%")
                            .font(.caption)
                        Spacer()
                        Text("\(uploadedSize) / \(totalSize)")
                            .font(.caption)
                    }
                    .padding(.horizontal)
                    
                    HStack {
                        Text("速度: \(uploadSpeed)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("已用时间: \(elapsedTime)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal)
                    
                    if !estimatedTimeRemaining.isEmpty {
                        Text("预计剩余: \(estimatedTimeRemaining)")
                            .font(.caption2)
                            .foregroundColor(.blue)
                    }
        }
        .padding()
                .background(Color.gray.opacity(0.1))
                .cornerRadius(10)
                .padding(.horizontal)
            }
        }
        // 当 selectedPhotoItem 发生变化时，异步加载 Data 和 Image
        .onChange(of: selectedPhotoItem) {
            Task {
                print("触发selectedPhotoItem")
                await loadSelectedPhoto()
            }
        }
    }
    
    // MARK: - 批量上传视图
    var batchUploadView: some View {
        VStack {
            // 选择按钮
            HStack(spacing: 12) {
                PhotosPicker(selection: $selectedPhotoItems,
                            maxSelectionCount: 1000,  // 设置一个很大的数值（iOS 某些版本 nil 可能不生效）
                            matching: .any(of: [.images, .livePhotos, .videos]), photoLibrary: .shared()) {
                    HStack {
                        Image(systemName: "photo.on.rectangle.angled")
                        Text("选择照片")
                    }
                    .font(.headline)
                    .foregroundColor(.white)
                    .padding()
                    .background(Color.blue)
                    .cornerRadius(10)
                }
                .onChange(of: selectedPhotoItems) {
                    // 重置上传状态，确保可以看到新选择的图片列表
                    isUploading = false
                    uploadedCount = 0
                    totalCount = 0
                    successCount = 0
                    existingCount = 0
                    failedCount = 0
                    
                    Task {
                        await loadBatchMedia()
                    }
                }
                
                Button(action: {
                    showCustomPicker = true
                }) {
                    HStack {
                        Image(systemName: "checkmark.circle.fill")
                        Text("全选照片")
                    }
                    .font(.headline)
                    .foregroundColor(.white)
                    .padding()
                    .background(Color.blue)
                    .cornerRadius(10)
                }
            }
            .sheet(isPresented: $showCustomPicker) {
                CustomMediaPicker { selectedAssets in
                    // 重置上传状态，确保可以看到新选择的图片列表
                    isUploading = false
                    uploadedCount = 0
                    totalCount = 0
                    successCount = 0
                    existingCount = 0
                    failedCount = 0
                    
                    Task {
                        await loadAssetsDirectly(selectedAssets)
                    }
                }
            }
            
            // 加载进度提示
            if isLoadingMedia {
                VStack(spacing: 8) {
                    HStack {
                        ProgressView()
                            .scaleEffect(0.8)
                        Text("正在加载文件...")
                            .font(.subheadline)
                            .foregroundColor(.blue)
                    }
                    
                    if !loadingProgress.isEmpty {
                        Text(loadingProgress)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    
                    Text("💡 提示：大视频文件加载较慢，请耐心等待")
                        .font(.caption2)
                        .foregroundColor(.orange)
                }
                .padding()
                .background(Color.blue.opacity(0.1))
                .cornerRadius(10)
                .padding(.horizontal)
            }
            
            // 选择统计
            if !selectedPhotoItems.isEmpty && !isLoadingMedia {
                VStack(spacing: 4) {
                    Text("已选中 \(selectedPhotoItems.count) 个文件")
                        .font(.caption)
                        .foregroundColor(.blue)
                    
                    if selectedPhotoItems.count > 100 {
                        Text("⚠️ 选择了大量文件，加载可能需要较长时间")
                            .font(.caption2)
                            .foregroundColor(.orange)
                    }
                }
                .padding(.top, 8)
            }
            
            // 已选择的文件列表
            if !mediaItems.isEmpty {
                VStack(spacing: 4) {
                    Text("已加载 \(mediaItems.count) 个文件")
                        .font(.headline)
                    
                    if selectedPhotoItems.count != mediaItems.count {
                        Text("⚠️ 加载不完整：期望 \(selectedPhotoItems.count) 个，实际 \(mediaItems.count) 个")
                            .font(.caption)
                            .foregroundColor(.red)
                        
                        Button("重新加载") {
                            Task {
                                await loadBatchMedia()
                            }
                        }
                        .font(.caption)
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.top)
                
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(mediaItems.indices, id: \.self) { index in
                            MediaItemRow(item: mediaItems[index], index: index) {
                                mediaItems.remove(at: index)
                            }
                        }
                    }
                    .padding()
                }
                .frame(maxHeight: 400)
                

                
                // 批量上传按钮
                VStack(spacing: 10) {
                    if isUploading {
                        VStack(spacing: 8) {
                            ProgressView(value: Double(uploadedCount), total: Double(totalCount))
                                .progressViewStyle(.linear)
                            
                            Text("\(uploadedCount) / \(totalCount) 已处理")
                                .font(.headline)
                                .foregroundColor(.primary)
                            
                            HStack(spacing: 16) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundColor(.green)
                                            .font(.caption)
                                        Text("新上传: \(successCount)")
                                            .font(.caption)
                                            .foregroundColor(.green)
                                    }
                                    
                                    HStack(spacing: 4) {
                                        Image(systemName: "checkmark.circle")
                                            .foregroundColor(.blue)
                                            .font(.caption)
                                        Text("已存在: \(existingCount)")
                                            .font(.caption)
                                            .foregroundColor(.blue)
                                    }
                                }
                                
                                Spacer()
                                
                                VStack(alignment: .trailing, spacing: 2) {
                                    HStack(spacing: 4) {
                                        Text("总成功: \(successCount + existingCount)")
                                            .font(.caption)
                                            .foregroundColor(.green)
                                            .fontWeight(.semibold)
                                        Image(systemName: "arrow.up.circle.fill")
                                            .foregroundColor(.green)
                                            .font(.caption)
                                    }
                                    
                                    if failedCount > 0 {
                                        HStack(spacing: 4) {
                                            Text("失败: \(failedCount)")
                                                .font(.caption)
                                                .foregroundColor(.red)
                                            Image(systemName: "xmark.circle.fill")
                                                .foregroundColor(.red)
                                                .font(.caption)
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 8)
                            
                            Text("并发数: \(maxConcurrentUploads)")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            
                            // 📊 正在加载的文件列表（内存监控）- 使用快照避免频繁刷新
                            if !loadingFilesSnapshot.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Divider()
                                        .padding(.vertical, 4)
                                    
                                    HStack {
                                        Image(systemName: "arrow.down.circle.fill")
                                            .foregroundColor(.orange)
                                            .font(.caption)
                                        Text("正在加载 (\(loadingFilesSnapshot.count)个文件)")
                                            .font(.caption)
                                            .fontWeight(.semibold)
                                            .foregroundColor(.orange)
                                        
                                        Spacer()
                                        
                                        Text(getCurrentMemoryUsage())
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.orange.opacity(0.1))
                                            .cornerRadius(4)
                                    }
                                    
                                    ForEach(loadingFilesSnapshot, id: \.fileName) { info in
                                        HStack(spacing: 8) {
                                            Image(systemName: info.fileType == "视频" ? "video.fill" : (info.fileType == "图片" ? "photo.fill" : "livephoto"))
                                                .font(.caption2)
                                                .foregroundColor(.orange)
                                            
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(info.fileName)
                                                    .font(.caption2)
                                                    .lineLimit(1)
                                                
                                                HStack(spacing: 6) {
                                                    Text(info.formattedSize)
                                                        .font(.caption2)
                                                        .foregroundColor(.secondary)
                                                    
                                                    Text("•")
                                                        .font(.caption2)
                                                        .foregroundColor(.secondary)
                                                    
                                                    Text(info.loadingDuration)
                                                        .font(.caption2)
                                                        .foregroundColor(.secondary)
                                                }
                                            }
                                            
                                            Spacer()
                                        }
                                        .padding(.vertical, 2)
                                        .padding(.horizontal, 8)
                                        .background(Color.orange.opacity(0.05))
                                        .cornerRadius(6)
                                    }
                                }
                                .padding(.top, 8)
                            }
                        }
                        .padding()
                        .background(Color.blue.opacity(0.05))
                        .cornerRadius(12)
                    } else {
                        // 上传完成后显示总结
                        if uploadedCount > 0 && uploadedCount == totalCount {
                            VStack(spacing: 12) {
                                HStack {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.title)
                                        .foregroundColor(.green)
                                    Text("上传完成")
                                        .font(.title3)
                                        .fontWeight(.bold)
                                        .foregroundColor(.primary)
                                }
                                
                                VStack(spacing: 8) {
                                    HStack {
                                        Text("总处理:")
                                            .font(.subheadline)
                                            .foregroundColor(.secondary)
                                        Spacer()
                                        Text("\(totalCount) 个文件")
                                            .font(.subheadline)
                                            .fontWeight(.semibold)
                                    }
                                    
                                    Divider()
                                    
                                    HStack {
                                        HStack(spacing: 4) {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.caption)
                                                .foregroundColor(.green)
                                            Text("新上传:")
                                                .font(.subheadline)
                                        }
                                        Spacer()
                                        Text("\(successCount)")
                                            .font(.subheadline)
                                            .fontWeight(.semibold)
                                            .foregroundColor(.green)
                                    }
                                    
                                    HStack {
                                        HStack(spacing: 4) {
                                            Image(systemName: "checkmark.circle")
                                                .font(.caption)
                                                .foregroundColor(.blue)
                                            Text("已存在:")
                                                .font(.subheadline)
                                        }
                                        Spacer()
                                        Text("\(existingCount)")
                                            .font(.subheadline)
                                            .fontWeight(.semibold)
                                            .foregroundColor(.blue)
                                    }
                                    
                                    if failedCount > 0 {
                                        HStack {
                                            HStack(spacing: 4) {
                                                Image(systemName: "xmark.circle.fill")
                                                    .font(.caption)
                                                    .foregroundColor(.red)
                                                Text("失败:")
                                                    .font(.subheadline)
                                            }
                                            Spacer()
                                            Text("\(failedCount)")
                                                .font(.subheadline)
                                                .fontWeight(.semibold)
                                                .foregroundColor(.red)
                                        }
                                    }
                                    
                                    Divider()
                                    
                                    HStack {
                                        Text("总成功:")
                                            .font(.headline)
                                            .foregroundColor(.primary)
                                        Spacer()
                                        Text("\(successCount + existingCount)")
                                            .font(.headline)
                                            .fontWeight(.bold)
                                            .foregroundColor(.green)
                                    }
                                }
                                .padding(.horizontal, 12)
                            }
                            .padding()
                            .background(Color.green.opacity(0.08))
                            .cornerRadius(12)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.green.opacity(0.3), lineWidth: 1)
                            )
                        }
                        
                        Button(action: {
                            // 始终弹出服务器选择页面，让用户选择重新扫描或使用旧服务器
                            showServerSelection = true
                        }) {
                            HStack {
                                Image(systemName: "icloud.and.arrow.up")
                                Text("开始批量上传")
                            }
                            .font(.headline)
                            .foregroundColor(.white)
                            .padding()
                            .frame(maxWidth: .infinity)
                            .background(Color.blue)
                            .cornerRadius(10)
                        }
                        .disabled(mediaItems.isEmpty)
                        
                        Button(action: {
                            cleanupBatchTempFiles()
                            mediaItems.removeAll()
                            selectedPhotoItems.removeAll()
                            // 🔥 清空缓存以释放内存
                            ThumbnailCache.shared.clearCache()
                        }) {
                            HStack {
                                Image(systemName: "trash")
                                Text("清空列表")
                            }
                            .font(.subheadline)
                            .foregroundColor(.red)
                        }
                        .disabled(mediaItems.isEmpty)
                    }
                }
                .padding()
            } else {
                Spacer()
                VStack(spacing: 20) {
                    Image(systemName: "photo.stack")
                        .font(.system(size: 60))
                        .foregroundColor(.gray)
                    Text("选择要批量上传的文件")
                        .foregroundColor(.gray)
                }
                Spacer()
            }
        }
    }
    
    // 加载选中的媒体（照片、Live Photo 或视频）
    private func loadSelectedPhoto() async {
        guard let selectedPhotoItem = selectedPhotoItem else {
            resetPhotoStates()
            return
        }
        
        // 设置加载状态
        isLoadingMedia = true
        loadingProgress = "正在加载文件..."
        
        print("进入loadSelectedPhoto方法")
        // 首先尝试加载为视频
        if let movie = try? await selectedPhotoItem.loadTransferable(type: VideoTransferable.self) {
            // 这是一个视频
            print("开始加载视频")
            self.isVideo = true
            self.isLivePhoto = false
            self.videoURL = movie.url
            
            // 获取视频信息
            await extractVideoInfo(from: movie.url)
            print("✅ 成功加载视频")
            
        } else if let livePhoto = try? await selectedPhotoItem.loadTransferable(type: PHLivePhoto.self) {
            // 这是一个 Live Photo
            self.isVideo = false
            self.isLivePhoto = true
            self.livePhoto = livePhoto
            print("✅ 成功加载 Live Photo")
            
            // 获取 Live Photo 的资源（图片和视频）
            await extractLivePhotoResources()
            
        } else if let data = try? await selectedPhotoItem.loadTransferable(type: Data.self) {
            // 这是一个普通照片
            self.isVideo = false
            self.isLivePhoto = false
            self.livePhoto = nil
            self.imageData = data
            
                    if let uiImage = UIImage(data: data) {
                        self.selectedImage = Image(uiImage: uiImage)
                print("✅ 成功加载普通照片")
                    } else {
                print("❌ 无法将 Data 转换为 UIImage")
                        self.selectedImage = nil
                    }
                } else {
            print("❌ 加载媒体失败")
            resetPhotoStates()
        }
        
        // 完成加载，重置加载状态
        isLoadingMedia = false
        loadingProgress = ""
    }
    
    // 提取视频信息（时长、缩略图等）
    private func extractVideoInfo(from url: URL) async {
        // 使用 AVURLAsset 代替已弃用的 AVAsset(url:)
        let asset = AVURLAsset(url: url)
        
        // 获取视频时长
        if let duration = try? await asset.load(.duration) {
            self.videoDuration = CMTimeGetSeconds(duration)
            print("📹 视频时长: \(String(format: "%.1f", videoDuration))秒")
        }
        
        // 生成缩略图
        let imageGenerator = AVAssetImageGenerator(asset: asset)
        imageGenerator.appliesPreferredTrackTransform = true
        
        // 使用新的异步 API 生成缩略图（iOS 16.0+）
        if #available(iOS 16.0, *) {
            // 使用 Task-based API
            do {
                let (cgImage, _) = try await imageGenerator.image(at: .zero)
                let uiImage = UIImage(cgImage: cgImage)
                await MainActor.run {
                    self.videoThumbnail = Image(uiImage: uiImage)
                }
                print("✅ 生成视频缩略图成功")
            } catch {
                print("❌ 生成视频缩略图失败: \(error.localizedDescription)")
            }
        } else {
            // 向后兼容旧版本
            await generateThumbnailLegacy(imageGenerator: imageGenerator)
        }
    }
    
    // 兼容旧版本的缩略图生成方法
    private func generateThumbnailLegacy(imageGenerator: AVAssetImageGenerator) async {
        await withCheckedContinuation { continuation in
            imageGenerator.generateCGImagesAsynchronously(forTimes: [NSValue(time: .zero)]) { _, image, _, result, error in
                if result == .succeeded, let image = image {
                    let uiImage = UIImage(cgImage: image)
                    DispatchQueue.main.async {
                        self.videoThumbnail = Image(uiImage: uiImage)
                    }
                    print("✅ 生成视频缩略图成功")
                } else if let error = error {
                    print("❌ 生成视频缩略图失败: \(error.localizedDescription)")
                }
                continuation.resume()
            }
        }
    }
    
    // 提取 Live Photo 的图片和视频资源
    private func extractLivePhotoResources() async {
        guard let photoItem = selectedPhotoItem else { return }
        
        // 方法1: 尝试通过 asset identifier 获取（如果可用）
        if let assetIdentifier = photoItem.itemIdentifier {
            print("🔍 使用 asset identifier 方式提取资源")
            await extractResourcesViaAsset(assetIdentifier: assetIdentifier)
        } else {
            // 方法2: 使用 PHLivePhoto 资源直接提取
            print("🔍 使用 PHLivePhoto 资源方式提取")
            await extractResourcesDirectly()
        }
    }
    
    // 通过 Asset Identifier 提取资源
    private func extractResourcesViaAsset(assetIdentifier: String) async {
        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [assetIdentifier], options: nil)
        guard let asset = fetchResult.firstObject else {
            print("❌ 无法获取 PHAsset")
            await extractResourcesDirectly() // 降级到直接提取方式
            return
        }
        
        // 🔑 保存当前选中的 PHAsset，用于后续元数据提取
        await MainActor.run {
            self.selectedAsset = asset
        }
        
        // 检查是否有相册访问权限
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status != .authorized {
            print("⚠️ 需要相册访问权限来读取 Live Photo 资源")
            let newStatus = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            if newStatus != .authorized {
                print("❌ 未授予相册访问权限")
                await extractResourcesDirectly() // 降级到直接提取方式
                return
            }
        }
        
        // 获取 Live Photo 的图片资源
        let imageManager = cachingImageManager  // 🔑 使用缓存管理器
        let imageOptions = PHImageRequestOptions()
        imageOptions.isSynchronous = false
        imageOptions.deliveryMode = .highQualityFormat
        imageOptions.isNetworkAccessAllowed = true
        
        // 添加 iCloud 下载进度监听
        imageOptions.progressHandler = { progress, error, stop, info in
            DispatchQueue.main.async {
                if progress > 0 && progress < 1 {
                    self.isDownloadingFromiCloud = true
                    self.iCloudDownloadProgress = progress
                    print("📥 从 iCloud 下载图片中... \(Int(progress * 100))%")
                } else if progress >= 1 {
                    self.isDownloadingFromiCloud = false
                    print("✅ iCloud 图片下载完成")
                }
                
                if let error = error {
                    print("❌ iCloud 下载失败: \(error.localizedDescription)")
                    self.isDownloadingFromiCloud = false
                }
            }
        }
        
        imageManager.requestImageDataAndOrientation(for: asset, options: imageOptions) { data, _, _, _ in
            DispatchQueue.main.async {
                self.isDownloadingFromiCloud = false
                
                if let data = data {
                    self.livePhotoImageData = data
                    if let uiImage = UIImage(data: data) {
                        self.selectedImage = Image(uiImage: uiImage)
                    }
                    self.imageData = data
                    print("✅ 提取 Live Photo 图片资源成功，大小: \(data.count) 字节")
                } else {
                    print("⚠️ 通过 Asset 方式提取图片失败，尝试其他方式")
                }
            }
        }
        
        // 获取 Live Photo 的视频资源
        let videoOptions = PHVideoRequestOptions()
        videoOptions.isNetworkAccessAllowed = true
        videoOptions.deliveryMode = .highQualityFormat
        
        // 添加视频 iCloud 下载进度监听
        videoOptions.progressHandler = { progress, error, stop, info in
            DispatchQueue.main.async {
                if progress > 0 && progress < 1 {
                    self.isDownloadingFromiCloud = true
                    self.iCloudDownloadProgress = progress
                    print("📥 从 iCloud 下载视频中... \(Int(progress * 100))%")
                } else if progress >= 1 {
                    self.isDownloadingFromiCloud = false
                    print("✅ iCloud 视频下载完成")
                }
                
                if let error = error {
                    print("❌ iCloud 视频下载失败: \(error.localizedDescription)")
                    self.isDownloadingFromiCloud = false
                }
            }
        }
        
        imageManager.requestAVAsset(forVideo: asset, options: videoOptions) { avAsset, _, _ in
            if let urlAsset = avAsset as? AVURLAsset {
                self.livePhotoVideoURL = urlAsset.url
                print("✅ 提取 Live Photo 视频资源成功: \(urlAsset.url.path)")
            } else {
                print("❌ 无法提取 Live Photo 视频资源")
            }
        }
    }
    
    // 直接从 PhotosPickerItem 提取资源（备用方案）
    private func extractResourcesDirectly() async {
        guard let photoItem = selectedPhotoItem else { return }
        
        // 提取图片数据
        if let imageData = try? await photoItem.loadTransferable(type: Data.self) {
            self.livePhotoImageData = imageData
            self.imageData = imageData
            
            if let uiImage = UIImage(data: imageData) {
                self.selectedImage = Image(uiImage: uiImage)
            }
            print("✅ 直接提取 Live Photo 图片资源成功，大小: \(imageData.count) 字节")
        } else {
            print("⚠️ 无法直接提取图片数据")
        }
        
        // 尝试导出 Live Photo 到临时文件
        if let livePhoto = self.livePhoto {
            await exportLivePhotoToTemporaryFiles(livePhoto: livePhoto)
        }
    }
    
    // 将 Live Photo 导出到临时文件
    private func exportLivePhotoToTemporaryFiles(livePhoto: PHLivePhoto) async {
        print("📦 尝试将 Live Photo 导出到临时文件...")
        
        // 使用 PHAssetResource 获取资源
        let resources = PHAssetResource.assetResources(for: livePhoto)
        
        for resource in resources {
            let resourceType = resource.type
            print("📄 发现资源类型: \(resourceType.rawValue)")
            
            if resourceType == .photo {
                // 这是图片资源
                await extractPhotoResource(resource: resource)
            } else if resourceType == .pairedVideo {
                // 这是配对的视频资源
                await extractVideoResource(resource: resource)
            }
        }
    }
    
    // 提取照片资源
    private func extractPhotoResource(resource: PHAssetResource) async {
        let tempImageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("livephoto_image_\(UUID().uuidString)")
            .appendingPathExtension(resource.uniformTypeIdentifier.split(separator: ".").last.map(String.init) ?? "heic")
        
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        
        // 添加 iCloud 下载进度监听
        options.progressHandler = { progress in
            DispatchQueue.main.async {
                if progress > 0 && progress < 1 {
                    self.isDownloadingFromiCloud = true
                    self.iCloudDownloadProgress = progress
                    print("📥 从 iCloud 下载 Live Photo 图片... \(Int(progress * 100))%")
                } else if progress >= 1 {
                    self.isDownloadingFromiCloud = false
                    print("✅ iCloud 图片下载完成")
                }
            }
        }
        
        await withCheckedContinuation { continuation in
            PHAssetResourceManager.default().writeData(for: resource, toFile: tempImageURL, options: options) { error in
                DispatchQueue.main.async {
                    self.isDownloadingFromiCloud = false
                }
                if let error = error {
                    print("❌ 提取图片资源失败: \(error.localizedDescription)")
                } else {
                    if let imageData = try? Data(contentsOf: tempImageURL) {
                        DispatchQueue.main.async {
                            self.livePhotoImageData = imageData
                            self.imageData = imageData
                            if let uiImage = UIImage(data: imageData) {
                                self.selectedImage = Image(uiImage: uiImage)
                            }
                        }
                        print("✅ 提取 Live Photo 图片资源成功，大小: \(imageData.count) 字节")
                    }
                    // 清理临时文件
                    try? FileManager.default.removeItem(at: tempImageURL)
                }
                continuation.resume()
            }
        }
    }
    
    // 提取视频资源
    private func extractVideoResource(resource: PHAssetResource) async {
        let tempVideoURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("livephoto_video_\(UUID().uuidString).mov")
        
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        
        // 添加 iCloud 下载进度监听
        options.progressHandler = { progress in
            DispatchQueue.main.async {
                if progress > 0 && progress < 1 {
                    self.isDownloadingFromiCloud = true
                    self.iCloudDownloadProgress = progress
                    print("📥 从 iCloud 下载 Live Photo 视频... \(Int(progress * 100))%")
                } else if progress >= 1 {
                    self.isDownloadingFromiCloud = false
                    print("✅ iCloud 视频下载完成")
                }
            }
        }
        
        await withCheckedContinuation { continuation in
            PHAssetResourceManager.default().writeData(for: resource, toFile: tempVideoURL, options: options) { error in
                DispatchQueue.main.async {
                    self.isDownloadingFromiCloud = false
                }
                if let error = error {
                    print("❌ 提取视频资源失败: \(error.localizedDescription)")
                } else {
                    DispatchQueue.main.async {
                        self.livePhotoVideoURL = tempVideoURL
                    }
                    print("✅ 提取 Live Photo 视频资源成功: \(tempVideoURL.path)")
                    print("📹 视频文件大小: \((try? FileManager.default.attributesOfItem(atPath: tempVideoURL.path)[.size] as? Int64) ?? 0) 字节")
                }
                continuation.resume()
            }
        }
    }
    
    // 重置照片状态
    private func resetPhotoStates() {
        // 清理临时视频文件（Live Photo）
        if let videoURL = self.livePhotoVideoURL,
           videoURL.path.contains(FileManager.default.temporaryDirectory.path) {
            try? FileManager.default.removeItem(at: videoURL)
            print("🗑️ 清理 Live Photo 临时视频文件")
        }
        
        // 清理视频临时文件
        if let videoURL = self.videoURL,
           videoURL.path.contains(FileManager.default.temporaryDirectory.path) {
            try? FileManager.default.removeItem(at: videoURL)
            print("🗑️ 清理视频临时文件")
        }
        
        // 重置所有状态
                    self.imageData = nil
                    self.selectedImage = nil
        self.livePhoto = nil
        self.isLivePhoto = false
        self.livePhotoVideoURL = nil
        self.livePhotoImageData = nil
        self.selectedAsset = nil
        self.isVideo = false
        self.videoURL = nil
        self.videoThumbnail = nil
        self.videoDuration = 0
    }
    
    // MARK: - 批量上传功能
    
    // 获取照片/视频的原始文件名
    private func getFileName(from photoItem: PhotosPickerItem, asset: PHAsset? = nil) -> String {
        // 方法1: 如果有 PHAsset，从 PHAssetResource 获取
        if let asset = asset {
            let resources = PHAssetResource.assetResources(for: asset)
            if let resource = resources.first {
                return resource.originalFilename
            }
        }
        
        // 方法2: 如果有 itemIdentifier，尝试获取
        if let assetIdentifier = photoItem.itemIdentifier {
            let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [assetIdentifier], options: nil)
            if let asset = fetchResult.firstObject {
                let resources = PHAssetResource.assetResources(for: asset)
                if let resource = resources.first {
                    return resource.originalFilename
                }
            }
        }
        
        // 方法3: 使用默认名称
        return "file_\(UUID().uuidString.prefix(8))"
    }
    
    // 从 URL 获取文件名
    private func getFileName(from url: URL) -> String {
        return url.lastPathComponent
    }
    
    // 批量加载媒体（延迟加载优化版本 - 只加载缩略图 - 并发优化）
    private func loadBatchMedia() async {
        // 设置加载状态
        isLoadingMedia = true
        mediaItems.removeAll()
        
        let totalCount = selectedPhotoItems.count
        let startTime = Date()  // 🔥 性能监控
        print("📦 开始快速并发加载（仅缩略图），共选择 \(totalCount) 个文件")
        
        // 🚀 使用 TaskGroup 实现并发加载（更简洁的实现，类似另一个项目）
        let loadedItems = await withTaskGroup(of: MediaItem?.self) { group in
            // 为每个文件创建并发任务（不使用 enumerated）
            for photoItem in selectedPhotoItems {
                group.addTask {
                    await self.loadMediaThumbnailConcurrent(photoItem: photoItem)
                }
            }
            
            // 收集结果并更新进度
            var results: [MediaItem] = []
            var loadedCount = 0
            
            for await case let item? in group {
                results.append(item)
                loadedCount += 1
                
                // 更新UI进度
                await MainActor.run {
                    self.loadingProgress = "正在加载 \(loadedCount)/\(totalCount)"
                }
                
                print("✅ 已加载 \(loadedCount)/\(totalCount)")
            }
            
            return results
        }
        
        // 更新媒体项列表（按照原始顺序或者其他排序方式）
        mediaItems = loadedItems
        
        // 完成加载，更新UI状态
        isLoadingMedia = false
        loadingProgress = ""
        
        // 🔥 性能统计
        let elapsedTime = Date().timeIntervalSince(startTime)
        let averageTime = totalCount > 0 ? elapsedTime / Double(totalCount) : 0
        
        print("📦 快速并发加载完成，共 \(mediaItems.count) 个文件（仅缩略图，上传时才加载完整数据）")
        print("⚡️ 性能统计：")
        print("   - 实际耗时: \(String(format: "%.2f", elapsedTime))秒")
        print("   - 平均每个: \(String(format: "%.3f", averageTime))秒")
        print("   - 并发优势: 使用并发加载替代顺序加载")
        
        // 计算缓存命中率
        if totalCount > 0 {
            let cacheHitCount = mediaItems.filter { $0.thumbnail != nil }.count
            let cacheHitRate = Double(cacheHitCount) / Double(totalCount) * 100
            print("   - 缓存命中率: \(String(format: "%.1f", cacheHitRate))%")
        }
    }
    
    // 从自定义选择器直接加载PHAsset数组
    private func loadAssetsDirectly(_ assets: [PHAsset]) async {
        // 设置加载状态
        isLoadingMedia = true
        mediaItems.removeAll()
        selectedPhotoItems.removeAll()
        
        let totalCount = assets.count
        let startTime = Date()
        print("📦 从自定义选择器加载，共选择 \(totalCount) 个文件")
        
        // 使用 TaskGroup 实现并发加载
        let loadedItems = await withTaskGroup(of: MediaItem?.self) { group in
            for asset in assets {
                group.addTask {
                    let fileName = self.getFileNameFromAsset(asset)
                    return await self.loadMediaFromAssetFast(asset: asset, photoItem: nil, fileName: fileName)
                }
            }
            
            // 收集结果并更新进度
            var results: [MediaItem] = []
            var loadedCount = 0
            
            for await case let item? in group {
                results.append(item)
                loadedCount += 1
                
                // 更新UI进度
                await MainActor.run {
                    self.loadingProgress = "正在加载 \(loadedCount)/\(totalCount)"
                }
                
                print("✅ 已加载 \(loadedCount)/\(totalCount)")
            }
            
            return results
        }
        
        // 更新媒体项列表
        mediaItems = loadedItems
        
        // 完成加载，更新UI状态
        isLoadingMedia = false
        loadingProgress = ""
        
        // 性能统计
        let elapsedTime = Date().timeIntervalSince(startTime)
        let averageTime = totalCount > 0 ? elapsedTime / Double(totalCount) : 0
        
        print("📦 自定义选择器加载完成，共 \(mediaItems.count) 个文件")
        print("⚡️ 性能统计：")
        print("   - 实际耗时: \(String(format: "%.2f", elapsedTime))秒")
        print("   - 平均每个: \(String(format: "%.3f", averageTime))秒")
    }
    
    // 从PHAsset获取文件名
    private func getFileNameFromAsset(_ asset: PHAsset) -> String {
        let resources = PHAssetResource.assetResources(for: asset)
        return resources.first?.originalFilename ?? "未知文件.jpg"
    }
    
    // 快速加载单个媒体的缩略图和元数据（并发版本 - 简化版）
    private func loadMediaThumbnailConcurrent(photoItem: PhotosPickerItem) async -> MediaItem? {
        let fileName = getFileName(from: photoItem)
        
        // 🔥 使用优化的 getPHAsset 方法（会触发 itemIdentifier 的可用性）
//        let asset = await getPHAssetFromPickerItem(from: photoItem)
//    
//        if let asset = asset {
//            print("✅ 成功获取 PHAsset: \(fileName)")
//            return await loadMediaFromAssetFast(asset: asset, photoItem: photoItem, fileName: fileName)
//        } else {
//            // 降级：使用占位符（延迟到上传时加载）
//            print("⚠️ 无法获取 PHAsset，使用占位符: \(fileName)")
//            return loadMediaFallbackSync(photoItem: photoItem, fileName: fileName)
//        }
        guard let asset = await getPHAsset(from: photoItem) else { return nil }
        return await loadMediaFromAssetFast(asset: asset, photoItem: photoItem, fileName: fileName)
    }
    
    private func getPHAsset(from pickerItem: PhotosPickerItem) async -> PHAsset? {
        return await withCheckedContinuation { continuation in
            // 修复：正确处理可选类型的 itemIdentifier
            if let localIdentifier = pickerItem.itemIdentifier, !localIdentifier.isEmpty {
                print("✅ itemIdentifier已经存在: \(localIdentifier)")
                let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
                continuation.resume(returning: fetchResult.firstObject)
            } else {
                Task {
                    print("🔄 触发 itemIdentifier 加载...")
                    // 尝试加载少量数据来触发 itemIdentifier 的可用性
                    let _ = try? await pickerItem.loadTransferable(type: Data.self)
                    
                    // 修复：再次检查 itemIdentifier
                    if let localIdentifier = pickerItem.itemIdentifier, !localIdentifier.isEmpty {
                        print("✅ 触发后成功获取 itemIdentifier: \(localIdentifier)")
                        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
                        continuation.resume(returning: fetchResult.firstObject)
                    } else {
                        print("❌ 触发后仍无法获取 itemIdentifier")
                        continuation.resume(returning: nil)
                    }
                }
            }
        }
    }
    
    // 🔥 关键修复：从 PhotosPickerItem 获取 PHAsset（会触发 itemIdentifier）
    private func getPHAssetFromPickerItem(from pickerItem: PhotosPickerItem) async -> PHAsset? {
        return await withCheckedContinuation { continuation in
            // 修复：正确处理可选类型的 itemIdentifier
            if let localIdentifier = pickerItem.itemIdentifier, !localIdentifier.isEmpty {
                print("✅ itemIdentifier已经存在: \(localIdentifier)")
                let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
                continuation.resume(returning: fetchResult.firstObject)
            } else {
                Task {
                    print("🔄 触发 itemIdentifier 加载...")
                    // 尝试加载少量数据来触发 itemIdentifier 的可用性
                    let _ = try? await pickerItem.loadTransferable(type: Data.self)
                    
                    // 修复：再次检查 itemIdentifier
                    if let localIdentifier = pickerItem.itemIdentifier, !localIdentifier.isEmpty {
                        print("✅ 触发后成功获取 itemIdentifier: \(localIdentifier)")
                        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
                        continuation.resume(returning: fetchResult.firstObject)
                    } else {
                        print("❌ 触发后仍无法获取 itemIdentifier")
                        continuation.resume(returning: nil)
                    }
                }
            }
        }
    }
    
    // 保留原始方法用于兼容（已废弃，建议使用并发版本）
    private func loadMediaThumbnail(photoItem: PhotosPickerItem, index: Int) async {
        // 获取文件名
        let fileName = getFileName(from: photoItem)
        
        // 🔥 使用优化的 getPHAsset 方法
        let asset = await getPHAssetFromPickerItem(from: photoItem)
        
        // 根据 asset 类型判断媒体类型
        if let asset = asset {
            await loadMediaFromAsset(asset: asset, photoItem: photoItem, fileName: fileName)
        } else {
            // 降级：使用占位符（延迟到上传时加载）
            print("⚠️ 使用占位符方案: \(fileName)")
            await loadMediaFallback(photoItem: photoItem, fileName: fileName)
        }
    }
    
    // 从 PHAsset 快速加载元数据和缩略图（优化版本 - 使用缓存和统一元数据提取）
    private func loadMediaFromAssetFast(asset: PHAsset, photoItem: PhotosPickerItem?, fileName: String) async -> MediaItem? {
        // 🔑 使用缓存优化的图片管理器
        let imageManager = cachingImageManager
        
        // 🔥 统一提取元数据
        let metadata = MediaMetadata.extract(from: asset, fileName: fileName)
        print("📊 元数据: \(metadata.formattedFileSize), \(metadata.pixelWidth)×\(metadata.pixelHeight)")
        
        // 🔥 关键修复：先检查缓存
        let cachedThumbnail: Image?
        if let cachedImage = ThumbnailCache.shared.thumbnail(for: asset.localIdentifier) {
            cachedThumbnail = Image(uiImage: cachedImage)
            print("⚡️ 命中缓存: \(fileName)")
        } else {
            cachedThumbnail = nil
        }
        
        // 判断媒体类型
        if metadata.mediaType == .video {
            // 视频：加载缩略图和时长
            print("🎬 检测到视频: \(fileName), 时长: \(metadata.formattedDuration ?? "未知")")
            
            // 如果没有缓存，请求系统缓存的真实缩略图（极快）
            let thumbnail: Image?
            if let cached = cachedThumbnail {
                thumbnail = cached
            } else {
                thumbnail = await withCheckedContinuation { (continuation: CheckedContinuation<Image?, Never>) in
                    let options = PHImageRequestOptions()
                    options.deliveryMode = .fastFormat  // 🔑 快速模式：使用系统已有的缩略图
                    options.resizeMode = .fast  // 🔑 快速缩放
                    options.isSynchronous = false  // 🔑 异步模式，不阻塞
                    options.isNetworkAccessAllowed = true  // 🔥 允许从 iCloud 下载
                    
                    // 🔑 使用小尺寸缩略图（激进优化：100x100）
                    imageManager.requestImage(
                        for: asset,
                        targetSize: CGSize(width: 100, height: 100),
                        contentMode: .aspectFill,
                        options: options
                    ) { image, info in
                        if let image = image {
                            // 🔥 保存到缓存
                            ThumbnailCache.shared.setThumbnail(image, for: asset.localIdentifier)
                            continuation.resume(returning: Image(uiImage: image))
                        } else {
                            continuation.resume(returning: nil)
                        }
                    }
                }
            }
            
            return MediaItem(
                type: .video,
                thumbnail: thumbnail,
                url: nil,  // 不加载完整 URL
                duration: metadata.duration,
                fileName: metadata.fileName,
                creationDate: metadata.creationDate,  // 🔑 保存原始创建时间
                photoPickerItem: photoItem,
                asset: asset,
                isDataLoaded: false  // 标记未加载完整数据
            )
            
        } else if metadata.isLivePhoto {
            // Live Photo：加载缩略图
            print("📸 检测到 Live Photo: \(fileName)")
            
            // 如果没有缓存，请求系统缓存的真实缩略图
            let thumbnail: Image?
            if let cached = cachedThumbnail {
                thumbnail = cached
            } else {
                thumbnail = await withCheckedContinuation { (continuation: CheckedContinuation<Image?, Never>) in
                    let options = PHImageRequestOptions()
                    options.deliveryMode = .fastFormat
                    options.resizeMode = .fast
                    options.isSynchronous = false
                    options.isNetworkAccessAllowed = true  // 🔥 允许从 iCloud 下载
                    
                    imageManager.requestImage(
                        for: asset,
                        targetSize: CGSize(width: 100, height: 100),
                        contentMode: .aspectFill,
                        options: options
                    ) { image, info in
                        if let image = image {
                            // 🔥 保存到缓存
                            ThumbnailCache.shared.setThumbnail(image, for: asset.localIdentifier)
                            continuation.resume(returning: Image(uiImage: image))
                        } else {
                            continuation.resume(returning: nil)
                        }
                    }
                }
            }
            
            return MediaItem(
                type: .livePhoto,
                thumbnail: thumbnail,
                fileName: metadata.fileName,
                creationDate: metadata.creationDate,  // 🔑 保存原始创建时间
                livePhotoImageData: nil,
                livePhotoVideoURL: nil,
                photoPickerItem: photoItem,
                asset: asset,
                isDataLoaded: false
            )
            
        } else {
            // 普通图片：加载缩略图
            print("🖼️ 检测到普通图片: \(fileName), 尺寸: \(metadata.pixelWidth)×\(metadata.pixelHeight)")
            
            // 如果没有缓存，请求系统缓存的真实缩略图
            let thumbnail: Image?
            if let cached = cachedThumbnail {
                thumbnail = cached
            } else {
                thumbnail = await withCheckedContinuation { (continuation: CheckedContinuation<Image?, Never>) in
                    let options = PHImageRequestOptions()
                    options.deliveryMode = .fastFormat
                    options.resizeMode = .fast
                    options.isSynchronous = false
                    options.isNetworkAccessAllowed = true  // 🔥 允许从 iCloud 下载
                    
                    imageManager.requestImage(
                        for: asset,
                        targetSize: CGSize(width: 100, height: 100),
                        contentMode: .aspectFill,
                        options: options
                    ) { image, info in
                        if let image = image {
                            // 🔥 保存到缓存
                            ThumbnailCache.shared.setThumbnail(image, for: asset.localIdentifier)
                            continuation.resume(returning: Image(uiImage: image))
                        } else {
                            continuation.resume(returning: nil)
                        }
                    }
                }
            }
            
            return MediaItem(
                type: .image,
                thumbnail: thumbnail,
                data: nil,
                fileName: metadata.fileName,
                creationDate: metadata.creationDate,  // 🔑 保存原始创建时间
                photoPickerItem: photoItem,
                asset: asset,
                isDataLoaded: false
            )
        }
    }
    
    // 快速获取缩略图（统一方法，减少重复代码）
    private func requestThumbnail(for asset: PHAsset, cached: Image?) async -> Image? {
        // 如果有缓存，直接返回
        if let cached = cached {
            return cached
        }
        
        // 请求系统缓存的缩略图
        return await withCheckedContinuation { (continuation: CheckedContinuation<Image?, Never>) in
            let options = PHImageRequestOptions()
            options.deliveryMode = .fastFormat
            options.resizeMode = .fast
            options.isSynchronous = false
            options.isNetworkAccessAllowed = true
            
            cachingImageManager.requestImage(
                for: asset,
                targetSize: CGSize(width: 100, height: 100),
                contentMode: .aspectFill,
                options: options
            ) { image, info in
                if let image = image {
                    ThumbnailCache.shared.setThumbnail(image, for: asset.localIdentifier)
                    continuation.resume(returning: Image(uiImage: image))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
    
    // 保留原始方法用于兼容（已废弃）
    private func loadMediaFromAsset(asset: PHAsset, photoItem: PhotosPickerItem, fileName: String) async {
        // 🔑 使用缓存优化的图片管理器
        let imageManager = cachingImageManager
        
        // 判断媒体类型
        if asset.mediaType == .video {
            // 视频：加载缩略图和时长
            print("🎬 检测到视频: \(fileName)")
            
            let duration = asset.duration
            
            // 请求系统缓存的真实缩略图（极快）
            let thumbnail = await withCheckedContinuation { (continuation: CheckedContinuation<Image?, Never>) in
                let options = PHImageRequestOptions()
                options.deliveryMode = .fastFormat  // 🔑 快速模式：使用系统已有的缩略图
                options.resizeMode = .fast  // 🔑 快速缩放
                options.isSynchronous = false  // 🔑 异步模式，不阻塞
                options.isNetworkAccessAllowed = false  // 🔑 不从 iCloud 下载
                
                // 🔑 使用 PHImageManagerMaximumSize 的缩略图版本
                imageManager.requestImage(
                    for: asset,
                    targetSize: CGSize(width: 100, height: 100),  // 小尺寸缩略图
                    contentMode: .aspectFill,
                    options: options
                ) { image, info in
                    // 只在获得图片时才 resume
                    if let image = image {
                        continuation.resume(returning: Image(uiImage: image))
                    } else if let info = info,
                              let cancelled = info[PHImageCancelledKey] as? Bool,
                              cancelled {
                        continuation.resume(returning: nil)
                    } else if let info = info,
                              let error = info[PHImageErrorKey] as? Error {
                        print("⚠️ 缩略图加载错误: \(error.localizedDescription)")
                        continuation.resume(returning: nil)
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
            
            let item = MediaItem(
                type: .video,
                thumbnail: thumbnail,
                url: nil,  // 不加载完整 URL
                duration: duration,
                fileName: fileName,
                photoPickerItem: photoItem,
                asset: asset,
                isDataLoaded: false  // 标记未加载完整数据
            )
            mediaItems.append(item)
            print("✅ 视频缩略图加载完成: \(duration)秒, 文件名: \(fileName)")
            
        } else if asset.mediaSubtypes.contains(.photoLive) {
            // Live Photo：加载缩略图
            print("📸 检测到 Live Photo: \(fileName)")
            
            // 请求系统缓存的真实缩略图
            let thumbnail = await withCheckedContinuation { (continuation: CheckedContinuation<Image?, Never>) in
                let options = PHImageRequestOptions()
                options.deliveryMode = .fastFormat  // 快速模式
                options.resizeMode = .fast
                options.isSynchronous = false  // 异步模式
                options.isNetworkAccessAllowed = false  // 不从 iCloud 下载
                
                imageManager.requestImage(
                    for: asset,
                    targetSize: CGSize(width: 100, height: 100),
                    contentMode: .aspectFill,
                    options: options
                ) { image, info in
                    if let image = image {
                        continuation.resume(returning: Image(uiImage: image))
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
            
            let item = MediaItem(
                type: .livePhoto,
                thumbnail: thumbnail,
                fileName: fileName,
                livePhotoImageData: nil,  // 不加载完整数据
                livePhotoVideoURL: nil,   // 不加载完整数据
                photoPickerItem: photoItem,
                asset: asset,
                isDataLoaded: false  // 标记未加载完整数据
            )
            mediaItems.append(item)
            print("✅ Live Photo 缩略图加载完成, 文件名: \(fileName)")
            
        } else {
            // 普通图片：加载缩略图
            print("🖼️ 检测到普通图片: \(fileName)")
            
            // 请求系统缓存的真实缩略图
            let thumbnail = await withCheckedContinuation { (continuation: CheckedContinuation<Image?, Never>) in
                let options = PHImageRequestOptions()
                options.deliveryMode = .fastFormat  // 快速模式
                options.resizeMode = .fast
                options.isSynchronous = false  // 异步模式
                options.isNetworkAccessAllowed = false  // 不从 iCloud 下载
                
                imageManager.requestImage(
                    for: asset,
                    targetSize: CGSize(width: 100, height: 100),
                    contentMode: .aspectFill,
                    options: options
                ) { image, info in
                    if let image = image {
                        continuation.resume(returning: Image(uiImage: image))
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
            
            let item = MediaItem(
                type: .image,
                thumbnail: thumbnail,
                data: nil,  // 不加载完整数据
                fileName: fileName,
                photoPickerItem: photoItem,
                asset: asset,
                isDataLoaded: false  // 标记未加载完整数据
            )
            mediaItems.append(item)
            print("✅ 图片缩略图加载完成, 文件名: \(fileName)")
        }
    }
    
    // 降级方案：无法获取 asset 时的加载方法（同步版本）
    private func loadMediaFallbackSync(photoItem: PhotosPickerItem, fileName: String) -> MediaItem {
        print("⚠️ 无法获取 PHAsset，使用占位符（延迟到上传时加载）")
        
        // 🔑 关键：不加载任何数据，只保存引用
        let placeholderImage = Image(systemName: "photo")
        
        return MediaItem(
            type: .image,
            thumbnail: placeholderImage,
            data: nil,
            fileName: fileName,
            photoPickerItem: photoItem,
            isDataLoaded: false
        )
    }
    
    // 降级方案：无法获取 asset 时的加载方法（异步版本 - 保留兼容）
    private func loadMediaFallback(photoItem: PhotosPickerItem, fileName: String) async {
        print("⚠️ 无法获取 PHAsset，使用占位符（延迟到上传时加载）")
        
        // 🔑 关键：不加载任何数据，只保存引用
        // 使用系统默认图标作为占位符
        let placeholderImage = Image(systemName: "photo")
        
        let item = MediaItem(
            type: .image,  // 默认作为图片，上传时会判断实际类型
            thumbnail: placeholderImage,
            data: nil,
            fileName: fileName,
            photoPickerItem: photoItem,
            isDataLoaded: false
        )
        mediaItems.append(item)
        print("✅ 使用占位符完成, 文件名: \(fileName)")
    }
    
    // 延迟加载完整数据（在上传时调用）
    private func loadFullData(for item: inout MediaItem) async throws {
        // 如果已经加载过，直接返回
        guard !item.isDataLoaded else {
            print("📋 数据已加载，跳过: \(item.fileName)")
            return
        }
        
        // 🔍 获取文件大小（用于监控）
        var fileSize: Int64 = 0
        if let asset = item.asset {
            fileSize = await getAssetFileSize(asset: asset)
        }
        
        // 📊 记录开始加载（用于内存监控）
        let fileType = item.type == .image ? "图片" : (item.type == .video ? "视频" : "Live Photo")
        let fileName = item.fileName  // 复制到局部变量，避免在闭包中捕获 inout 参数
        let loadingInfo = LoadingFileInfo(
            fileName: fileName,
            fileSize: fileSize,
            fileType: fileType,
            startTime: Date()
        )
        
        // 记录到监控列表
        await MainActor.run {
            loadingFiles[fileName] = loadingInfo
            updateLoadingFilesSnapshot(force: true)  // 强制立即更新 UI
        }
        
        // 打印到控制台
        print("📥 开始加载完整数据: \(fileName) - 大小: \(loadingInfo.formattedSize)")
        printLoadingStatus()
        
        // 确保无论成功或失败都清理（延迟一点确保UI能看到）
        defer {
            Task { @MainActor in
                // 延迟 0.3 秒再清理，确保用户能看到 UI
                try? await Task.sleep(nanoseconds: 300_000_000)  // 0.3 秒
                self.loadingFiles.removeValue(forKey: fileName)
                self.updateLoadingFilesSnapshot(force: true)
                print("✅ 完成/取消加载: \(fileName)")
            }
        }
        
        // 🔥 视频文件大小限制检查（防止内存溢出）
        if item.type == .video {
            let maxVideoSize: Int64 = 5 * 1024 * 1024 * 1024  //
            
            // 检查文件大小
            if fileSize > maxVideoSize {
                let sizeInGB = Double(fileSize) / (1024.0 * 1024.0 * 1024.0)
                let errorMsg = String(format: "视频文件过大(%.2fGB)，超过0.5GB限制，跳过上传", sizeInGB)
                print("⚠️ \(errorMsg): \(fileName)")
                throw NSError(domain: "FileSizeError", code: -2, userInfo: [NSLocalizedDescriptionKey: errorMsg])
            }
        }
        
        switch item.type {
        case .image:
            // 加载完整图片数据
            // 🔥 优先使用PHAsset方式，因为它能保留完整的EXIF数据
            if let asset = item.asset {
                // 方案1：从 PHAsset 加载（优先，保留EXIF）
                print("📥 从 PHAsset 加载图片数据（保留EXIF）: \(item.fileName)")
                let imageData = await loadImageDataWithEXIF(from: asset)
                if let imageData = imageData {
                    item.data = imageData
                    item.isDataLoaded = true
                    
                    // 验证EXIF数据
                    if EXIFHelper.hasEXIFData(in: imageData) {
                        print("✅ 图片完整数据加载成功（从 PHAsset，包含EXIF）: \(imageData.count) 字节")
                        EXIFHelper.printEXIFInfo(from: imageData)
                    } else {
                        print("⚠️ 图片完整数据加载成功（从 PHAsset）: \(imageData.count) 字节，但不包含EXIF数据")
                    }
                } else {
                    throw NSError(domain: "LoadError", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法从 PHAsset 加载图片数据"])
                }
            } else if let photoItem = item.photoPickerItem {
                // 方案2：降级到 PhotoPickerItem（可能丢失EXIF）
                print("⚠️ 从 PhotoPickerItem 加载（可能丢失EXIF）")
                if let data = try? await photoItem.loadTransferable(type: Data.self) {
                    item.data = data
                    item.isDataLoaded = true
                    
                    // 验证EXIF数据
                    if EXIFHelper.hasEXIFData(in: data) {
                        print("✅ 图片完整数据加载成功（从 PhotoPickerItem，包含EXIF）: \(data.count) 字节")
                        EXIFHelper.printEXIFInfo(from: data)
                    } else {
                        print("⚠️ 图片完整数据加载成功（从 PhotoPickerItem）: \(data.count) 字节，但不包含EXIF数据")
                    }
                } else {
                    throw NSError(domain: "LoadError", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法加载图片数据"])
                }
            } else {
                throw NSError(domain: "LoadError", code: -1, userInfo: [NSLocalizedDescriptionKey: "缺少 PhotoPickerItem 或 PHAsset"])
            }
            
        case .video:
            // 视频已经有 URL，无需重新加载
            if item.url != nil {
                item.isDataLoaded = true
                print("✅ 视频 URL 已存在，无需加载")
            } else if let photoItem = item.photoPickerItem {
                // 方案1：从 PhotoPickerItem 加载
                if let movie = try? await photoItem.loadTransferable(type: VideoTransferable.self) {
                    item.url = movie.url
                    item.isDataLoaded = true
                    print("✅ 视频 URL 加载成功（从 PhotoPickerItem）")
                } else {
                    throw NSError(domain: "LoadError", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法加载视频数据"])
                }
            } else if let asset = item.asset {
                // 方案2：从 PHAsset 加载（用于自定义选择器）
                print("📥 从 PHAsset 加载视频 URL: \(item.fileName)")
                let videoURL = await loadVideoURL(from: asset)
                if let videoURL = videoURL {
                    item.url = videoURL
                    item.isDataLoaded = true
                    print("✅ 视频 URL 加载成功（从 PHAsset）")
                } else {
                    throw NSError(domain: "LoadError", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法从 PHAsset 加载视频 URL"])
                }
            } else {
                throw NSError(domain: "LoadError", code: -1, userInfo: [NSLocalizedDescriptionKey: "缺少 PhotoPickerItem 或 PHAsset"])
            }
            
        case .livePhoto:
            // 加载 Live Photo 的图片和视频资源
            if let asset = item.asset {
                // 使用 PHAsset 提取完整资源
                await extractFullLivePhotoResources(asset: asset, item: &item)
                item.isDataLoaded = true
                print("✅ Live Photo 完整数据加载成功")
            } else if let photoItem = item.photoPickerItem {
                // 降级方案：从 PhotoPickerItem 提取
                if let livePhoto = try? await photoItem.loadTransferable(type: PHLivePhoto.self) {
                    await extractFullLivePhotoResourcesFromPHLivePhoto(livePhoto: livePhoto, item: &item)
                    item.isDataLoaded = true
                    print("✅ Live Photo 完整数据加载成功（降级方案）")
                } else {
                    throw NSError(domain: "LoadError", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法加载 Live Photo 数据"])
                }
            }
        }
    }
    
    // 📊 更新加载文件快照（节流：最多每0.5秒更新一次UI）
    private func updateLoadingFilesSnapshot(force: Bool = false) {
        let now = Date()
        let timeSinceLastUpdate = now.timeIntervalSince(lastUIUpdateTime)
        
        // 如果距离上次更新不到 0.5 秒，跳过更新（除非强制更新或列表为空）
        guard force || timeSinceLastUpdate > 0.5 || loadingFiles.isEmpty else {
            return
        }
        
        lastUIUpdateTime = now
        loadingFilesSnapshot = Array(loadingFiles.values.sorted { $0.startTime < $1.startTime })
    }
    
    // 📊 打印当前正在加载的文件状态（用于内存调试）- 仅控制台输出
    private func printLoadingStatusToConsole() {
        guard !loadingFiles.isEmpty else {
            return
        }
        
        let totalSize = loadingFiles.values.reduce(0) { $0 + $1.fileSize }
        let memoryUsage = getCurrentMemoryUsage()
        
        let separator = String(repeating: "=", count: 60)
        print("\n" + separator)
        print("📊 当前正在加载的文件 (\(loadingFiles.count)个) | 内存使用: \(memoryUsage)")
        print(separator)
        
        // 按开始时间排序
        let sortedFiles = loadingFiles.values.sorted { $0.startTime < $1.startTime }
        
        for (index, info) in sortedFiles.enumerated() {
            print("  [\(index + 1)] \(info.fileType) | \(info.formattedSize) | \(info.loadingDuration) | \(info.fileName)")
        }
        
        print("  总计加载中: \(formatFileSize(totalSize))")
        print(separator + "\n")
    }
    
    // 简化版：只打印关键信息，减少调用
    private func printLoadingStatus() {
        let count = loadingFiles.count
        if count > 0 {
            let memoryUsage = getCurrentMemoryUsage()
            print("📊 正在加载 \(count) 个文件 | 内存: \(memoryUsage)")
        }
    }
    
    // 获取当前内存使用情况（使用 phys_footprint 获取更准确的内存占用）
    private func getCurrentMemoryUsage() -> String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        
        let kerr: kern_return_t = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(
                    mach_task_self_,
                    task_flavor_t(TASK_VM_INFO),
                    $0,
                    &count
                )
            }
        }
        
        guard kerr == KERN_SUCCESS else {
            return "未知"
        }
        
        // 使用 phys_footprint 获取实际物理内存占用（更准确）
        let usedMemory = Double(info.phys_footprint) / (1024.0 * 1024.0)  // MB
        
        if usedMemory > 1024 {
            return String(format: "%.2f GB", usedMemory / 1024.0)
        } else {
            return String(format: "%.1f MB", usedMemory)
        }
    }
    
    // 获取PHAsset文件大小
    private func getAssetFileSize(asset: PHAsset) async -> Int64 {
        return await withCheckedContinuation { continuation in
            let resources = PHAssetResource.assetResources(for: asset)
            var totalSize: Int64 = 0
            
            for resource in resources {
                if let unsignedSize = resource.value(forKey: "fileSize") as? Int64 {
                    totalSize += unsignedSize
                }
            }
            
            continuation.resume(returning: totalSize)
        }
    }
    
    // 格式化文件大小
    private func formatFileSize(_ size: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: size)
    }
    
    // 从 PHAsset 加载图片数据（保留EXIF）
    private func loadImageDataWithEXIF(from asset: PHAsset) async -> Data? {
        return await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            options.isSynchronous = false
            // 🔑 关键：不进行任何格式转换，保留原始数据和EXIF
            options.resizeMode = .none
            options.isNetworkAccessAllowed = true
            
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, dataUTI, orientation, info in
                if let data = data {
                    print("✅ 成功获取图片数据（包含EXIF）: \(data.count) 字节")
                    if let uti = dataUTI {
                        print("   格式: \(uti)")
                    }
                    print("   方向: \(orientation.rawValue)")
                    
                    // 验证EXIF数据
                    if EXIFHelper.hasEXIFData(in: data) {
                        print("   ✅ 包含EXIF元数据")
                    } else {
                        print("   ⚠️ 不包含EXIF元数据")
                    }
                    
                    continuation.resume(returning: data)
                } else {
                    print("❌ 无法获取图片数据")
                    if let error = info?[PHImageErrorKey] as? Error {
                        print("   错误: \(error.localizedDescription)")
                    }
                    continuation.resume(returning: nil)
                }
            }
        }
    }
    
    // 从 PHAsset 加载图片数据（兼容旧方法）
    private func loadImageData(from asset: PHAsset) async -> Data? {
        return await loadImageDataWithEXIF(from: asset)
    }
    
    // 从 PHAsset 加载视频 URL（保留元数据）
    private func loadVideoURL(from asset: PHAsset) async -> URL? {
        return await withCheckedContinuation { continuation in
            let options = PHVideoRequestOptions()
            options.deliveryMode = .highQualityFormat  // 🔑 使用高质量格式保留元数据
            options.isNetworkAccessAllowed = true
            
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, info in
                if let urlAsset = avAsset as? AVURLAsset {
                    let videoURL = urlAsset.url
                    print("✅ 成功获取视频 URL: \(videoURL)")
                    
                    // 验证视频元数据
                    Task {
                        if await VideoMetadataHelper.hasMetadata(in: videoURL) {
                            print("   ✅ 视频包含元数据")
                            if await VideoMetadataHelper.hasCreationDate(in: videoURL) {
                                print("   ✅ 包含创建时间")
                            }
                        } else {
                            print("   ⚠️ 视频不包含元数据")
                        }
                    }
                    
                    continuation.resume(returning: videoURL)
                } else {
                    print("❌ 无法获取视频 URL")
                    continuation.resume(returning: nil)
                }
            }
        }
    }
    
    // 从 PHAsset 提取完整 Live Photo 资源
    private func extractFullLivePhotoResources(asset: PHAsset, item: inout MediaItem) async {
        let imageManager = cachingImageManager  // 🔑 使用缓存管理器
        
        // 提取图片资源（保留EXIF）
        let imageData = await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.isSynchronous = true
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            options.resizeMode = .none  // 🔑 不调整大小，保留原始数据和EXIF
            
            options.progressHandler = { progress, error, stop, info in
                DispatchQueue.main.async {
                    if progress > 0 && progress < 1 {
                        print("📥 从 iCloud 下载图片 \(Int(progress * 100))%")
                    }
                }
            }
            
            imageManager.requestImageDataAndOrientation(for: asset, options: options) { data, dataUTI, orientation, info in
                if let data = data {
                    // 验证EXIF数据
                    if EXIFHelper.hasEXIFData(in: data) {
                        print("✅ Live Photo图片包含EXIF数据")
                    } else {
                        print("⚠️ Live Photo图片不包含EXIF数据")
                    }
                }
                continuation.resume(returning: data)
            }
        }
        
        // 🔧 修复：使用 PHAssetResource 提取 Live Photo 的配对视频
        let resources = PHAssetResource.assetResources(for: asset)
        var videoURL: URL? = nil
        
        // 查找配对视频资源
        for resource in resources {
            if resource.type == .pairedVideo {
                print("🎬 找到 Live Photo 配对视频资源")
                let tempVideoURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("livephoto_video_\(UUID().uuidString).mov")
                
                let resourceOptions = PHAssetResourceRequestOptions()
                resourceOptions.isNetworkAccessAllowed = true
                resourceOptions.progressHandler = { progress in
                    DispatchQueue.main.async {
                        if progress > 0 && progress < 1 {
                            print("📥 从 iCloud 下载视频 \(Int(progress * 100))%")
                        }
                    }
                }
                
                videoURL = await withCheckedContinuation { continuation in
                    PHAssetResourceManager.default().writeData(for: resource, toFile: tempVideoURL, options: resourceOptions) { error in
                        if let error = error {
                            print("❌ 写入视频文件失败: \(error.localizedDescription)")
                            continuation.resume(returning: nil)
                        } else {
                            print("✅ 视频文件写入成功: \(tempVideoURL.path)")
                            continuation.resume(returning: tempVideoURL)
                        }
                    }
                }
                break
            }
        }
        
        item.livePhotoImageData = imageData
        item.livePhotoVideoURL = videoURL
        
        if let imageData = imageData {
            print("✅ Live Photo 图片提取成功")
            // 验证EXIF
            if EXIFHelper.hasEXIFData(in: imageData) {
                EXIFHelper.printEXIFInfo(from: imageData)
            }
        } else {
            print("⚠️ Live Photo 图片提取失败")
        }
        
        if let videoURL = videoURL {
            print("✅ Live Photo 视频提取成功")
            // 验证视频元数据
            if await VideoMetadataHelper.hasMetadata(in: videoURL) {
                await VideoMetadataHelper.printMetadata(from: videoURL)
            } else {
                print("⚠️ Live Photo 视频不包含元数据")
            }
        } else {
            print("⚠️ Live Photo 视频提取失败")
        }
    }
    
    // 从 PHLivePhoto 提取完整资源（降级方案）
    private func extractFullLivePhotoResourcesFromPHLivePhoto(livePhoto: PHLivePhoto, item: inout MediaItem) async {
        let resources = PHAssetResource.assetResources(for: livePhoto)
        
        for resource in resources {
            if resource.type == .photo && item.livePhotoImageData == nil {
                print("📸 提取 Live Photo 图片资源")
                let tempImageURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("livephoto_image_\(UUID().uuidString).heic")
                
                let resourceOptions = PHAssetResourceRequestOptions()
                resourceOptions.isNetworkAccessAllowed = true
                resourceOptions.progressHandler = { progress in
                    DispatchQueue.main.async {
                        if progress > 0 && progress < 1 {
                            print("📥 从 iCloud 下载 Live Photo 图片 \(Int(progress * 100))%")
                        }
                    }
                }
                
                let imageData: Data? = await withCheckedContinuation { continuation in
                    PHAssetResourceManager.default().writeData(for: resource, toFile: tempImageURL, options: resourceOptions) { error in
                        if error == nil, let data = try? Data(contentsOf: tempImageURL) {
                            continuation.resume(returning: data)
                        } else {
                            continuation.resume(returning: nil)
                        }
                        try? FileManager.default.removeItem(at: tempImageURL)
                    }
                }
                
                item.livePhotoImageData = imageData
                
            } else if resource.type == .pairedVideo && item.livePhotoVideoURL == nil {
                print("🎬 提取 Live Photo 视频资源")
                let tempVideoURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("livephoto_video_\(UUID().uuidString).mov")
                
                let resourceOptions = PHAssetResourceRequestOptions()
                resourceOptions.isNetworkAccessAllowed = true
                resourceOptions.progressHandler = { progress in
                    DispatchQueue.main.async {
                        if progress > 0 && progress < 1 {
                            print("📥 从 iCloud 下载 Live Photo 视频 \(Int(progress * 100))%")
                        }
                    }
                }
                
                let videoURL: URL? = await withCheckedContinuation { continuation in
                    PHAssetResourceManager.default().writeData(for: resource, toFile: tempVideoURL, options: resourceOptions) { error in
                        if error == nil {
                            continuation.resume(returning: tempVideoURL)
                        } else {
                            continuation.resume(returning: nil)
                        }
                    }
                }
                
                item.livePhotoVideoURL = videoURL
            }
        }
    }
    
    // 批量上传（并发版本 + 延迟加载优化）
    private func batchUpload() async {
        isUploading = true
        uploadedCount = 0
        totalCount = mediaItems.count
        successCount = 0
        existingCount = 0
        failedCount = 0
        
        // 🔥 清空文件存在性缓存
        fileExistsCache.removeAll()
        
        print("🚀 开始批量上传，共 \(totalCount) 个文件，并发数: \(maxConcurrentUploads)")
        print("📡 当前服务器配置: \(serverHost):\(serverPort)")
        print("📡 图片上传URL: \(serverURL.absoluteString)")
        print("📡 视频上传URL: \(videoUploadURL.absoluteString)")
        print("📡 LivePhoto上传URL: \(livePhotoUploadURL.absoluteString)")
        print("📡 文件检查URL: \(checkFileExistsURL.absoluteString)")
        
        // 🔥 内存优化：上传前主动清理内存
        ThumbnailCache.shared.clearCache()
        cachingImageManager.stopCachingImagesForAllAssets()
        print("🧹 上传前清理内存")
        
        // 创建信号量控制并发数
        let semaphore = AsyncSemaphore(value: maxConcurrentUploads)
        
        // 使用 TaskGroup 进行并发上传
        await withTaskGroup(of: (Int, Result<(uploaded: Bool, message: String), Error>).self) { group in
            // 为每个文件添加上传任务
            for index in mediaItems.indices {
                let item = mediaItems[index]
                
                group.addTask {
                    // 等待信号量（控制并发数）
                    await semaphore.wait()
                    
                    // 更新状态为上传中
                    await MainActor.run {
                        self.mediaItems[index].uploadStatus = .uploading
                        print("📤 开始上传第 \(index + 1) 个文件: \(item.type)")
                    }
                    
                    // 执行上传
                    let result: Result<(uploaded: Bool, message: String), Error>
                    do {
                        // 获取当前 item 的基本信息（文件名和类型）
                        let currentItem = await MainActor.run { self.mediaItems[index] }
                        
                        // 🔍 第一步：先检查文件是否已存在于服务器（无需加载完整数据）
                        let fileType: String
                        switch currentItem.type {
                        case .image:
                            fileType = "image"
                        case .video:
                            fileType = "video"
                        case .livePhoto:
                            fileType = "livephoto"
                        }
                        
                        let fileExists = try await self.checkFileExists(fileName: currentItem.fileName, fileType: fileType)
                        
                        if fileExists {
                            // 文件已存在，跳过上传（无需加载完整数据，节省时间和内存）
                            print("✅ 文件已存在，跳过上传和数据加载: \(currentItem.fileName)")
                            result = .success((uploaded: false, message: "文件已存在"))
                        } else {
                            // 🔧 第二步：文件不存在，才进行延迟加载完整数据
                            var updatableItem = currentItem
                            if !updatableItem.isDataLoaded {
                                print("⏳ 延迟加载: 文件未上传，开始加载 \(updatableItem.fileName) 的完整数据")
                                
                                // 🔥 内存优化：加载前先释放缩略图
                                await MainActor.run {
                                    self.mediaItems[index].thumbnail = nil
                                }
                                
                                try await self.loadFullData(for: &updatableItem)
                                
                                // 更新到主数组 - Swift 6 并发安全修复
                                let loadedItem = updatableItem  // 创建常量避免捕获可变变量
                                await MainActor.run {
                                    self.mediaItems[index] = loadedItem
                                }
                                print("✅ 延迟加载: 完整数据加载完成")
                            }
                            
                            // 重新获取更新后的 item
                            let uploadItem = await MainActor.run { self.mediaItems[index] }
                            
                            // 第三步：执行上传
                            switch uploadItem.type {
                            case .image:
                                if let data = uploadItem.data {
                                    try await self.uploadSingleImage(data: data, fileName: uploadItem.fileName, asset: uploadItem.asset)
                                } else {
                                    throw NSError(domain: "UploadError", code: -1,
                                                userInfo: [NSLocalizedDescriptionKey: "图片数据为空"])
                                }
                                
                            case .video:
                                if let url = uploadItem.url {
                                    try await self.uploadSingleVideo(url: url, fileName: uploadItem.fileName, creationDate: uploadItem.creationDate, asset: uploadItem.asset) { progress, speed, uploadedSize, totalSize, estimatedTime, elapsedTime in
                                        Task { @MainActor in
                                            self.mediaItems[index].uploadProgress = progress
                                            self.mediaItems[index].uploadSpeed = speed
                                            self.mediaItems[index].uploadedSize = uploadedSize
                                            self.mediaItems[index].totalSize = totalSize
                                            self.mediaItems[index].estimatedTimeRemaining = estimatedTime
                                            self.mediaItems[index].elapsedTime = elapsedTime
                                        }
                                    }
                                } else {
                                    throw NSError(domain: "UploadError", code: -1,
                                                userInfo: [NSLocalizedDescriptionKey: "视频 URL 为空"])
                                }
                                
                            case .livePhoto:
                                if let imageData = uploadItem.livePhotoImageData,
                                   let videoURL = uploadItem.livePhotoVideoURL {
                                    // Live Photo 的图片和视频都来自同一个 PHAsset
                                    try await self.uploadSingleLivePhoto(imageData: imageData, videoURL: videoURL, fileName: uploadItem.fileName, imageAsset: uploadItem.asset, videoAsset: uploadItem.asset) { progress, speed, uploadedSize, totalSize, estimatedTime, elapsedTime in
                                        Task { @MainActor in
                                            self.mediaItems[index].uploadProgress = progress
                                            self.mediaItems[index].uploadSpeed = speed
                                            self.mediaItems[index].uploadedSize = uploadedSize
                                            self.mediaItems[index].totalSize = totalSize
                                            self.mediaItems[index].estimatedTimeRemaining = estimatedTime
                                            self.mediaItems[index].elapsedTime = elapsedTime
                                        }
                                    }
                                } else {
                                    throw NSError(domain: "LivePhotoUpload", code: -1,
                                                userInfo: [NSLocalizedDescriptionKey: "Live Photo 数据不完整"])
                                }
                            }
                            result = .success((uploaded: true, message: "上传成功"))
                        }
                    } catch {
                        result = .failure(error)
                    }
                    
                    // 释放信号量
                    await semaphore.signal()
                    
                    return (index, result)
                }
            }
            
            // 收集上传结果
            for await (index, result) in group {
                await MainActor.run {
                    switch result {
                    case .success(let info):
                        self.mediaItems[index].uploadStatus = .success
                        self.mediaItems[index].uploadProgress = 1.0
                        
                        // 设置不同的成功消息
                        if info.uploaded {
                            self.mediaItems[index].successMessage = "上传成功"
                            self.successCount += 1
                            print("✅ 第 \(index + 1) 个文件上传成功")
                        } else {
                            self.mediaItems[index].successMessage = "文件已存在"
                            self.existingCount += 1
                            print("⏭️ 第 \(index + 1) 个文件已存在，已跳过")
                        }
                        
                        // 🔥 内存优化：立即释放已上传文件的数据
                        self.releaseUploadedFileData(at: index)
                        
                    case .failure(let error):
                        self.mediaItems[index].uploadStatus = .failed(error.localizedDescription)
                        self.mediaItems[index].uploadProgress = 0
                        self.failedCount += 1
                        print("❌ 第 \(index + 1) 个文件上传失败: \(error.localizedDescription)")
                    }
                    
                    self.uploadedCount += 1
                    let totalSuccess = self.successCount + self.existingCount
                    print("📊 进度: \(self.uploadedCount)/\(self.totalCount) (成功: \(totalSuccess), 失败: \(self.failedCount))")
                    
                    // 🔥 内存优化：每上传5个文件清理一次缓存（激进优化）
                    if self.uploadedCount % 5 == 0 {
                        ThumbnailCache.shared.clearCache()
                        self.cachingImageManager.stopCachingImagesForAllAssets()
                        print("🧹 已上传 \(self.uploadedCount) 个文件，清理缓存释放内存")
                    }
                }
            }
        }
        
        isUploading = false
        
        // 统计各种状态的文件数量
        let successItems = mediaItems.filter { $0.uploadStatus == .success }
        let newUploadedItems = successItems.filter { $0.successMessage == "上传成功" }
        let existingItems = successItems.filter { $0.successMessage == "文件已存在" }
        let failedItems = mediaItems.filter { 
            if case .failed(_) = $0.uploadStatus { return true }
            return false
        }
        
        print("🎉 批量上传完成！")
        print("   ✅ 总成功: \(successItems.count)/\(totalCount)")
        print("   📤 新上传: \(newUploadedItems.count)")
        print("   ⏭️ 已存在: \(existingItems.count)")
        if failedItems.count > 0 {
            print("   ❌ 失败: \(failedItems.count)")
        }
        
        // 清理批量上传的临时 Live Photo 视频文件
        cleanupBatchTempFiles()
    }
    
    // 清理批量上传的临时文件
    private func cleanupBatchTempFiles() {
        for item in mediaItems where item.type == .livePhoto {
            if let videoURL = item.livePhotoVideoURL,
               videoURL.path.contains(FileManager.default.temporaryDirectory.path) {
                try? FileManager.default.removeItem(at: videoURL)
                print("🗑️ 清理 Live Photo 临时视频文件: \(videoURL.lastPathComponent)")
            }
        }
    }
    
    // 🔥 内存优化：释放已上传文件的数据
    private func releaseUploadedFileData(at index: Int) {
        guard index < mediaItems.count else { return }
        
        // 释放图片数据
        mediaItems[index].data = nil
        
        // 释放视频 URL（如果是临时文件）
        if let url = mediaItems[index].url, 
           url.path.contains(FileManager.default.temporaryDirectory.path) {
            try? FileManager.default.removeItem(at: url)
            mediaItems[index].url = nil
        }
        
        // 释放 Live Photo 数据
        mediaItems[index].livePhotoImageData = nil
        if let videoURL = mediaItems[index].livePhotoVideoURL,
           videoURL.path.contains(FileManager.default.temporaryDirectory.path) {
            try? FileManager.default.removeItem(at: videoURL)
            mediaItems[index].livePhotoVideoURL = nil
        }
        
        // 🔥 激进优化：也释放缩略图以进一步减少内存
        mediaItems[index].thumbnail = nil
        
        // 释放 PhotoPickerItem 和 PHAsset 引用
        mediaItems[index].photoPickerItem = nil
        mediaItems[index].asset = nil
        
        print("🧹 释放第 \(index + 1) 个文件的所有数据")
    }
    
    // 🔥 处理内存警告
    private func handleMemoryWarning() {
        print("⚠️ 收到内存警告，开始释放内存...")
        
        // 1. 清空缩略图缓存
        ThumbnailCache.shared.clearCache()
        
        // 2. 清空 PHCachingImageManager 的缓存
        cachingImageManager.stopCachingImagesForAllAssets()
        
        // 3. 释放已上传成功的文件数据
        for (index, item) in mediaItems.enumerated() {
            if item.uploadStatus == .success {
                releaseUploadedFileData(at: index)
            }
        }
        
        print("✅ 内存警告处理完成")
    }
    
    // MARK: - 文件存在性检查
    
    // 检查文件是否已存在于服务器
    private func checkFileExists(fileName: String, fileType: String) async throws -> Bool {
        // 🔥 先检查缓存，避免重复请求
        let cacheKey = "\(fileType)_\(fileName)"
        if let cached = fileExistsCache[cacheKey] {
            print("💾 使用缓存结果: \(fileName) - \(cached ? "已存在" : "不存在")")
            return cached
        }
        
        print("🔍 检查文件是否已存在: \(fileName), 类型: \(fileType)")
        print("   检查URL: \(checkFileExistsURL.absoluteString)")
        print("   当前服务器配置: \(serverHost):\(serverPort)")
        
        var request = URLRequest(url: checkFileExistsURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 10  // 10秒超时
        
        // 构建请求体
        let requestBody: [String: String] = [
            "fileName": fileName,
            "fileType": fileType
        ]
        
        request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)
        
        print("   发送检查请求...")
        
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
            print("   ✅ 收到响应")
        } catch {
            print("   ❌ 网络请求失败: \(error.localizedDescription)")
            if let urlError = error as? URLError {
                print("   错误代码: \(urlError.code.rawValue)")
                print("   错误详情: \(urlError)")
            }
            throw error
        }
        
        guard let httpResponse = response as? HTTPURLResponse else {
            print("   ❌ 响应类型无效")
            throw NSError(domain: "CheckError", code: -1, userInfo: [NSLocalizedDescriptionKey: "无效的响应"])
        }
        
        print("   响应状态码: \(httpResponse.statusCode)")
        
        guard httpResponse.statusCode == 200 else {
            let errorMsg = String(data: data, encoding: .utf8) ?? "未知错误"
            print("   ❌ 检查失败: \(errorMsg)")
            throw NSError(domain: "CheckError", code: httpResponse.statusCode, 
                        userInfo: [NSLocalizedDescriptionKey: "检查失败: \(errorMsg)"])
        }
        
        // 解析响应
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let exists = json["exists"] as? Bool {
            print("   ✅ 检查结果: 文件\(exists ? "已存在" : "不存在")")
            
            // 🔥 缓存结果，避免重复请求
            fileExistsCache[cacheKey] = exists
            
            return exists
        }
        
        throw NSError(domain: "CheckError", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法解析响应"])
    }
    
    // MARK: - 上传相关方法
    
    // 上传单个图片（返回结果，支持元数据）
    private func uploadSingleImage(data: Data, fileName: String = "image.jpg", asset: PHAsset? = nil) async throws {
        // 确保文件名不为空
        let actualFileName = fileName.isEmpty ? "image_\(UUID().uuidString.prefix(8)).jpg" : fileName
        
        print("📤 准备上传图片: \(actualFileName), 大小: \(data.count) 字节")
        print("   上传URL: \(serverURL.absoluteString)")
        print("   当前服务器配置: \(serverHost):\(serverPort)")
        
        // 🔍 检查并打印EXIF信息
        if EXIFHelper.hasEXIFData(in: data) {
            print("   ✅ 图片包含EXIF数据，将保留元数据上传")
            EXIFHelper.printEXIFInfo(from: data)
        } else {
            print("   ⚠️ 警告：图片不包含EXIF数据（可能已丢失拍摄时间等元数据）")
        }
        
        // 🔑 提取完整的图片元数据
        let completeMetadata = EXIFHelper.extractCompleteMetadata(from: data, asset: asset)
        
        // 序列化为JSON
        var metadataJSON: Data?
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            metadataJSON = try encoder.encode(completeMetadata)
            
            if let jsonString = String(data: metadataJSON!, encoding: .utf8) {
                print("📦 完整图片元数据JSON:")
                print(jsonString)
            }
        } catch {
            print("⚠️ 无法序列化元数据: \(error)")
        }
        
        // 确定文件扩展名和 Content-Type
        let ext = (actualFileName as NSString).pathExtension.lowercased()
        let contentType: String
        
        // 如果没有扩展名，尝试从数据判断
        if ext.isEmpty {
            // 检查数据头来判断图片类型
            if data.count >= 2 {
                let header = data.prefix(2)
                if header[0] == 0xFF && header[1] == 0xD8 {
                    contentType = "image/jpeg"
                } else if header[0] == 0x89 && header[1] == 0x50 {
                    contentType = "image/png"
                } else {
                    contentType = "image/jpeg"  // 默认
                }
            } else {
                contentType = "image/jpeg"
            }
        } else if ext == "heic" || ext == "heif" {
            contentType = "image/heic"
        } else if ext == "png" {
            contentType = "image/png"
        } else {
            contentType = "image/jpeg"
        }
        
        print("   文件类型: \(ext), Content-Type: \(contentType)")
        
        let boundary = UUID().uuidString
        
        // 🔑 使用自定义输入流（支持元数据）
        let inputStream = ImageMultipartInputStream(
            imageData: data,
            boundary: boundary,
            filename: actualFileName,
            contentType: contentType,
            metadata: metadataJSON
        )
        
        var request = URLRequest(url: serverURL)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("\(inputStream.totalLength)", forHTTPHeaderField: "Content-Length")
        request.timeoutInterval = 60  // 60秒超时
        
        // 使用流式上传
        request.httpBodyStream = inputStream
        
        print("   请求体大小: \(inputStream.totalLength) 字节")
        print("   上传URL: \(serverURL)")
        print("   开始上传...")
        
        let (responseData, response): (Data, URLResponse)
        do {
            (responseData, response) = try await URLSession.shared.data(for: request)
            print("   ✅ 上传完成，收到响应")
        } catch {
            print("   ❌ 上传失败: \(error.localizedDescription)")
            if let urlError = error as? URLError {
                print("   错误代码: \(urlError.code.rawValue)")
                switch urlError.code {
                case .timedOut:
                    print("   原因: 请求超时")
                case .cannotConnectToHost:
                    print("   原因: 无法连接到服务器")
                case .networkConnectionLost:
                    print("   原因: 网络连接丢失")
                case .notConnectedToInternet:
                    print("   原因: 未连接到网络")
                default:
                    print("   错误详情: \(urlError)")
                }
            }
            throw error
        }
        
        // 详细的响应日志
        if let httpResponse = response as? HTTPURLResponse {
            print("   服务器响应状态码: \(httpResponse.statusCode)")
            
            if let responseString = String(data: responseData, encoding: .utf8) {
                print("   服务器响应内容: \(responseString)")
            }
            
            if !(200...299).contains(httpResponse.statusCode) {
                let errorMessage = String(data: responseData, encoding: .utf8) ?? "未知错误"
                print("❌ 图片上传失败: HTTP \(httpResponse.statusCode) - \(errorMessage)")
                throw NSError(domain: "UploadError", code: httpResponse.statusCode, 
                            userInfo: [NSLocalizedDescriptionKey: "服务器返回错误: HTTP \(httpResponse.statusCode) - \(errorMessage)"])
            }
        } else {
            print("❌ 无法解析HTTP响应")
            throw URLError(.badServerResponse)
        }
        
        print("✅ 上传图片成功: \(actualFileName)")
    }
    
    // 上传单个视频（流式上传版本 - 避免内存溢出）
    private func uploadSingleVideo(url: URL, fileName: String? = nil, creationDate: Date? = nil, asset: PHAsset? = nil, progressHandler: ((Double, String, String, String, String, String) -> Void)? = nil) async throws {
        // 检查文件是否存在
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw URLError(.fileDoesNotExist)
        }
        
        // 🔍 检查并打印视频元数据
        print("📤 准备上传视频: \(url.lastPathComponent)")
        if await VideoMetadataHelper.hasMetadata(in: url) {
            print("   ✅ 视频包含元数据，将保留创建时间等信息")
            await VideoMetadataHelper.printMetadata(from: url)
        } else {
            print("   ⚠️ 警告：视频不包含元数据（可能已丢失创建时间等信息）")
        }
        
        // 使用传入的文件名，如果没有则使用 URL 的文件名
        let filename = fileName ?? url.lastPathComponent
        let fileExtension = (filename as NSString).pathExtension.lowercased()
        let contentType: String
        
        switch fileExtension {
        case "mov":
            contentType = "video/quicktime"
        case "mp4":
            contentType = "video/mp4"
        case "m4v":
            contentType = "video/x-m4v"
        default:
            contentType = "video/quicktime"
        }
        
        let boundary = UUID().uuidString
        
        // 🔑 提取完整的视频元数据
        let completeMetadata = await VideoMetadataHelper.extractCompleteMetadata(from: url, asset: asset)
        
        // 序列化为JSON
        var metadataJSON: Data?
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            metadataJSON = try encoder.encode(completeMetadata)
            
            if let jsonString = String(data: metadataJSON!, encoding: .utf8) {
                print("📦 完整元数据JSON:")
                print(jsonString)
            }
        } catch {
            print("⚠️ 无法序列化元数据: \(error)")
        }
        
        // 创建流式输入流（只在需要时读取文件数据，不会一次性加载整个文件）
        let inputStream = MultipartFormInputStream(
            fileURL: url,
            boundary: boundary,
            filename: filename,
            contentType: contentType,
            metadata: metadataJSON  // 🔑 传递元数据JSON
        )
        
        var request = URLRequest(url: videoUploadURL)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        
        // 设置请求体长度
        request.setValue("\(inputStream.totalLength)", forHTTPHeaderField: "Content-Length")
        
        // 🔑 关键：传递原始创建时间（避免使用临时文件的创建时间）
        if let creationDate = creationDate {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let creationDateString = formatter.string(from: creationDate)
            request.setValue(creationDateString, forHTTPHeaderField: "X-Original-Creation-Date")
            print("   📅 原始创建时间: \(creationDateString)")
            print("   ⚠️ 注意：临时文件的创建时间可能不同，请使用此Header中的时间")
        } else {
            print("   ⚠️ 警告：没有原始创建时间信息")
        }
        
        // 使用流式上传
        request.httpBodyStream = inputStream
        
        // 创建 URLSession 配置
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 300  // 5分钟超时
        configuration.timeoutIntervalForResource = 3600  // 1小时资源超时
        
        // 如果提供了进度回调，使用自定义 session
        if let progressHandler = progressHandler {
            let delegate = UploadDelegate()
            let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
            
            delegate.progressHandler = { progress, bytesSent, totalBytes, elapsed in
                let uploadedSize = self.formatBytes(bytesSent)
                let totalSize = self.formatBytes(totalBytes)
                let elapsedTime = self.formatTimeInterval(elapsed)
                
                var speed = ""
                var estimatedTime = ""
                if elapsed > 0 {
                    let speedValue = Double(bytesSent) / elapsed
                    speed = "\(self.formatBytes(Int64(speedValue)))/s"
                    
                    let remainingBytes = totalBytes - bytesSent
                    let remainingTime = Double(remainingBytes) / speedValue
                    estimatedTime = self.formatTimeInterval(remainingTime)
                }
                
                progressHandler(progress, speed, uploadedSize, totalSize, estimatedTime, elapsedTime)
            }
            
            // 使用流式请求上传
            let (responseData, response) = try await session.data(for: request)
            session.finishTasksAndInvalidate()
            
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                throw URLError(.badServerResponse)
            }
            
            print("✅ 上传视频成功（流式上传）: \(filename)")
        } else {
            let session = URLSession(configuration: configuration)
            let (responseData, response) = try await session.data(for: request)
            session.finishTasksAndInvalidate()
            
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                throw URLError(.badServerResponse)
            }
            
            print("✅ 上传视频成功（流式上传）: \(filename)")
        }
    }
    
    // 上传单个 Live Photo（图片 + 视频）- 流式上传版本
    private func uploadSingleLivePhoto(imageData: Data, videoURL: URL, fileName: String = "livephoto", imageAsset: PHAsset? = nil, videoAsset: PHAsset? = nil, progressHandler: ((Double, String, String, String, String, String) -> Void)? = nil) async throws {
        // 检查视频文件是否存在
        guard FileManager.default.fileExists(atPath: videoURL.path) else {
            throw URLError(.fileDoesNotExist)
        }
        
        // 获取视频文件大小（用于日志）
        let videoSize = (try? FileManager.default.attributesOfItem(atPath: videoURL.path)[.size] as? Int64) ?? 0
        print("📤 上传 Live Photo（流式+完整元数据）: 图片=\(imageData.count)字节, 视频=\(videoSize)字节, 文件名: \(fileName)")
        
        // 🔍 验证图片EXIF数据
        if EXIFHelper.hasEXIFData(in: imageData) {
            print("   ✅ Live Photo图片包含EXIF数据")
        } else {
            print("   ⚠️ Live Photo图片不包含EXIF数据")
        }
        
        // 🔍 验证视频元数据
        if await VideoMetadataHelper.hasMetadata(in: videoURL) {
            print("   ✅ Live Photo视频包含元数据")
        } else {
            print("   ⚠️ Live Photo视频不包含元数据")
        }
        
        // 📊 提取完整元数据
        let imageMetadata = EXIFHelper.extractCompleteMetadata(from: imageData, asset: imageAsset)
        let videoMetadata = await VideoMetadataHelper.extractCompleteMetadata(from: videoURL, asset: videoAsset)
        
        let livePhotoMetadata = LivePhotoCompleteMetadata(
            imageMetadata: imageMetadata,
            videoMetadata: videoMetadata
        )
        
        // 将元数据序列化为JSON
        var metadataData: Data?
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            metadataData = try encoder.encode(livePhotoMetadata)
            
            if let jsonString = String(data: metadataData!, encoding: .utf8) {
                print("   📊 Live Photo完整元数据（JSON预览）:")
                print(jsonString.prefix(500))
            }
        } catch {
            print("   ⚠️ 元数据序列化失败: \(error)")
        }
        
        // 生成图片和视频的文件名
        let baseFileName = (fileName as NSString).deletingPathExtension
        let imageFileName = "\(baseFileName).heic"
        let videoFileName = "\(baseFileName).mov"
        
        let boundary = UUID().uuidString
        
        // 创建流式输入流（图片用Data，视频用流式读取，元数据用JSON）
        let inputStream = LivePhotoMultipartInputStream(
            imageData: imageData,
            videoURL: videoURL,
            boundary: boundary,
            imageFileName: imageFileName,
            videoFileName: videoFileName,
            metadata: metadataData
        )
        
        var request = URLRequest(url: livePhotoUploadURL)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("\(inputStream.totalLength)", forHTTPHeaderField: "Content-Length")
        
        // 使用流式上传
        request.httpBodyStream = inputStream
        
        // 创建 URLSession 配置
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 300
        configuration.timeoutIntervalForResource = 3600
        
        // 如果提供了进度回调，使用自定义 session
        if let progressHandler = progressHandler {
            let delegate = UploadDelegate()
            let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
            
            delegate.progressHandler = { progress, bytesSent, totalBytes, elapsed in
                let uploadedSize = self.formatBytes(bytesSent)
                let totalSize = self.formatBytes(totalBytes)
                let elapsedTime = self.formatTimeInterval(elapsed)
                
                var speed = ""
                var estimatedTime = ""
                if elapsed > 0 {
                    let speedValue = Double(bytesSent) / elapsed
                    speed = "\(self.formatBytes(Int64(speedValue)))/s"
                    
                    let remainingBytes = totalBytes - bytesSent
                    let remainingTime = Double(remainingBytes) / speedValue
                    estimatedTime = self.formatTimeInterval(remainingTime)
                }
                
                progressHandler(progress, speed, uploadedSize, totalSize, estimatedTime, elapsedTime)
            }
            
            let (responseData, response) = try await session.data(for: request)
            session.finishTasksAndInvalidate()
            
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                throw URLError(.badServerResponse)
            }
            
            print("✅ Live Photo 上传成功（流式）: \(fileName)")
        } else {
            let session = URLSession(configuration: configuration)
            let (responseData, response) = try await session.data(for: request)
            session.finishTasksAndInvalidate()
            
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                throw URLError(.badServerResponse)
            }
            
            print("✅ Live Photo 上传成功（流式）: \(fileName)")
        }
    }
    
    // 异步上传图片函数
    private func uploadImage(imageData: Data) async {
        let boundary = UUID().uuidString
        var request = URLRequest(url: serverURL)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        
        var body = Data()
        
        // 添加 multipart/form-data 的头部
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"image.jpg\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        
        // 添加图片数据
        body.append(imageData)
        body.append("\r\n".data(using: .utf8)!)
        
        // 添加结束边界
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        
        // 注意：使用 upload(for:from:) 时不要设置 request.httpBody
        // 数据通过 from: 参数传递
        
        do {
            let (data, response) = try await URLSession.shared.upload(for: request, from: body)
            
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                let error = String(data: data, encoding: .utf8) ?? "未知错误"
                throw URLError(.badServerResponse, userInfo: ["message": error])
            }
            
            // 解析服务器响应
            let responseString = String(data: data, encoding: .utf8) ?? "无法解析响应"
            print("上传成功，服务器响应: \(responseString)")
            uploadStatus = "上传成功！"
        } catch {
            print("上传失败: \(error.localizedDescription)")
            uploadStatus = "上传失败: \(error.localizedDescription)"
        }
    }
    
    // 上传 Live Photo 的视频部分（动图）
    private func uploadLivePhotoVideo() async {
        guard let videoURL = livePhotoVideoURL else {
            uploadStatus = "❌ 没有可用的视频文件"
            return
        }
        
        // 检查文件是否存在
        guard FileManager.default.fileExists(atPath: videoURL.path) else {
            uploadStatus = "❌ 无法读取视频文件"
            return
        }
        
        // 获取视频文件大小
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: videoURL.path)[.size] as? Int64) ?? 0
        print("📤 准备上传视频（流式），大小: \(fileSize) 字节")
        
        do {
            // 使用流式上传（避免内存溢出）
            try await uploadSingleVideo(url: videoURL, fileName: "livephoto.mov")
            
            print("✅ 视频上传成功（流式上传）")
            uploadStatus = "✅ 动图上传成功！"
        } catch {
            print("❌ 视频上传失败: \(error.localizedDescription)")
            uploadStatus = "❌ 动图上传失败: \(error.localizedDescription)"
        }
    }
    
    // 上传完整的 Live Photo（图片 + 视频）
    private func uploadCompleteLivePhoto() async {
        guard let imageData = self.imageData,
              let videoURL = self.livePhotoVideoURL else {
            uploadStatus = "❌ 缺少必要的文件"
            return
        }
        
        // 检查视频文件是否存在
        guard FileManager.default.fileExists(atPath: videoURL.path) else {
            uploadStatus = "❌ 无法读取视频文件"
            return
        }
        
        // 获取视频文件大小
        let videoSize = (try? FileManager.default.attributesOfItem(atPath: videoURL.path)[.size] as? Int64) ?? 0
        
        print("📤 准备上传完整Live Photo（流式+完整元数据）")
        print("   图片大小: \(imageData.count) 字节")
        print("   视频大小: \(videoSize) 字节")
        
        // 重置进度
        uploadProgress = 0
        
        do {
            // 使用流式上传（避免内存溢出，传递完整元数据）
            // Live Photo 的图片和视频都来自同一个 PHAsset
            try await uploadSingleLivePhoto(imageData: imageData, videoURL: videoURL, fileName: "livephoto", imageAsset: selectedAsset, videoAsset: selectedAsset) { progress, speed, uploaded, total, estimatedTime, elapsed in
                Task { @MainActor in
                    self.uploadProgress = progress
                    
                    if !speed.isEmpty {
                        self.uploadStatus = "上传中: \(uploaded)/\(total) (\(Int(progress * 100))%) - \(speed)"
                    } else {
                        self.uploadStatus = "上传中: \(uploaded)/\(total) (\(Int(progress * 100))%)"
                    }
                }
            }
            
            // 上传完成
            print("✅ 完整Live Photo上传成功（流式上传）")
            uploadStatus = "✅ 完整Live Photo上传成功！"
            uploadProgress = 1.0
        } catch {
            print("❌ Live Photo上传失败: \(error.localizedDescription)")
            uploadStatus = "❌ Live Photo上传失败: \(error.localizedDescription)"
            uploadProgress = 0
        }
    }
    
    // 格式化字节大小
    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
    
    // 格式化时间间隔
    private func formatTimeInterval(_ interval: TimeInterval) -> String {
        let hours = Int(interval) / 3600
        let minutes = Int(interval) / 60 % 60
        let seconds = Int(interval) % 60
        
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        } else if minutes > 0 {
            return String(format: "%d:%02d", minutes, seconds)
        } else {
            return String(format: "%ds", seconds)
        }
    }
    
    // 上传视频
    private func uploadVideo() async {
        guard let videoURL = self.videoURL else {
            uploadStatus = "❌ 没有可用的视频文件"
            return
        }
        
        // 检查文件是否存在
        guard FileManager.default.fileExists(atPath: videoURL.path) else {
            uploadStatus = "❌ 无法读取视频文件"
            return
        }
        
        // 获取视频文件大小（用于日志显示）
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: videoURL.path)[.size] as? Int64) ?? 0
        
        print("📤 准备上传视频（流式上传）")
        print("   视频大小: \(fileSize) 字节 (\(formatBytes(fileSize)))")
        print("   视频时长: \(String(format: "%.1f", videoDuration))秒")
        
        // 获取视频文件扩展名
        let fileExtension = videoURL.pathExtension.lowercased()
        let filename: String
        
        switch fileExtension {
        case "mov":
            filename = "video.mov"
        case "mp4":
            filename = "video.mp4"
        case "m4v":
            filename = "video.m4v"
        default:
            filename = "video.\(fileExtension)"
        }
        
        // 重置进度状态
        uploadProgress = 0
        uploadSpeed = ""
        uploadedSize = ""
        totalSize = formatBytes(fileSize)
        estimatedTimeRemaining = ""
        elapsedTime = ""
        
        do {
            // 使用流式上传（避免内存溢出）
            try await uploadSingleVideo(url: videoURL, fileName: filename) { progress, speed, uploaded, total, estimatedTime, elapsed in
                Task { @MainActor in
                    self.uploadProgress = progress
                    self.uploadSpeed = speed
                    self.uploadedSize = uploaded
                    self.totalSize = total
                    self.estimatedTimeRemaining = estimatedTime
                    self.elapsedTime = elapsed
                }
            }
            
            // 上传完成
            uploadProgress = 1.0
            print("✅ 视频上传成功（流式上传）")
            uploadStatus = "✅ 视频上传成功！"
            
            // 2秒后隐藏进度条
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                self.uploadProgress = 0
            }
        } catch {
            print("❌ 视频上传失败: \(error.localizedDescription)")
            uploadStatus = "❌ 视频上传失败: \(error.localizedDescription)"
            uploadProgress = 0
        }
    }
}

// MARK: - 服务器选择视图
struct ServerSelectionView: View {
    @ObservedObject var serverDiscovery: ServerDiscoveryManager
    @Binding var selectedServer: ServerInfo?
    @Binding var serverHost: String
    @Binding var serverPort: String
    @Binding var isPresented: Bool
    @Binding var shouldStartUpload: Bool
    @Binding var showToast: Bool
    @Binding var toastMessage: String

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
        
        // 触发上传并关闭页面
        shouldStartUpload = true
        isPresented = false
        
        // 显示Toast提示
        toastMessage = "开始上传到 \(server.userName)"
        showToast = true
        print("🚀 触发上传并显示Toast")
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
        
        // 手动输入的服务器，直接开始上传
        shouldStartUpload = true
        isPresented = false
        
        // 显示Toast提示
        toastMessage = "开始上传到 \(manualIP)"
        showToast = true
        print("🚀 手动配置服务器，触发上传并显示Toast")
    }
}



#Preview {
    ContentView()
}

// MARK: - LivePhotoView
// 使用 UIViewRepresentable 包装 PHLivePhotoView 以在 SwiftUI 中显示 Live Photo
struct LivePhotoView: UIViewRepresentable {
    let livePhoto: PHLivePhoto
    
    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.livePhoto = livePhoto
        view.startPlayback(with: .hint) // 自动播放提示动画
        return view
    }
    
    func updateUIView(_ uiView: PHLivePhotoView, context: Context) {
        uiView.livePhoto = livePhoto
    }
}

// MARK: - VideoPlayerView
// 使用 AVPlayer 播放视频
struct VideoPlayerView: UIViewControllerRepresentable {
    let url: URL
    
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        let player = AVPlayer(url: url)
        controller.player = player
        controller.showsPlaybackControls = true
        
        // 自动循环播放
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem,
            queue: .main
        ) { _ in
            player.seek(to: .zero)
            player.play()
        }
        
        return controller
    }
    
    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        // 不需要更新
    }
}

// MARK: - VideoTransferable
// 用于从 PhotosPicker 加载视频
struct VideoTransferable: Transferable {
    let url: URL
    
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            // 将接收到的文件复制到临时目录
            let fileName = received.file.lastPathComponent
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("video_\(UUID().uuidString)_\(fileName)")
            
            try FileManager.default.copyItem(at: received.file, to: tempURL)
            return Self(url: tempURL)
        }
    }
}

// MARK: - MediaItemRow
// 显示单个媒体项的行视图
struct MediaItemRow: View {
    let item: MediaItem
    let index: Int
    let onDelete: () -> Void
    
    var body: some View {
        HStack(spacing: 12) {
            // 序号
            Text("\(index + 1)")
                .font(.headline)
                .foregroundColor(.white)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.blue))
            
            // 缩略图
            Group {
                if let thumbnail = item.thumbnail {
                    thumbnail
                        .resizable()
                        .scaledToFill()
                        .frame(width: 60, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.gray.opacity(0.3))
                        .frame(width: 60, height: 60)
                        .overlay(
                            Image(systemName: item.type == .livePhoto ? "livephoto" : "photo")
                                .foregroundColor(.white)
                        )
                }
            }
            
            // 信息
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    // 类型图标
                    Image(systemName: typeIcon)
                        .foregroundColor(typeColor)
                    
                    Text(typeText)
                        .font(.subheadline)
                        .fontWeight(.medium)
                    
                    Spacer()
                }
                
                // 文件名
                if !item.fileName.isEmpty {
                    Text(item.fileName)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                
                // 时长（如果是视频）
                if let duration = item.duration {
                    Text("时长: \(String(format: "%.1f", duration))秒")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                // 状态
                statusView
            }
            
            // 删除按钮
            if item.uploadStatus == .pending {
                Button(action: onDelete) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.red)
                        .imageScale(.large)
                }
            }
        }
        .padding()
        .background(Color.gray.opacity(0.1))
        .cornerRadius(10)
    }
    
    private var typeIcon: String {
        switch item.type {
        case .image: return "photo"
        case .livePhoto: return "livephoto"
        case .video: return "video"
        }
    }
    
    private var typeColor: Color {
        switch item.type {
        case .image: return .blue
        case .livePhoto: return .purple
        case .video: return .orange
        }
    }
    
    private var typeText: String {
        switch item.type {
        case .image: return "图片"
        case .livePhoto: return "Live Photo"
        case .video: return "视频"
        }
    }
    
    @ViewBuilder
    private var statusView: some View {
        switch item.uploadStatus {
        case .pending:
            Label("等待上传", systemImage: "clock")
                .font(.caption)
                .foregroundColor(.orange)
            
        case .uploading:
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    ProgressView()
                        .scaleEffect(0.8)
                    Text("上传中...")
                        .font(.caption)
                }
                .foregroundColor(.blue)
                
                // 如果有进度信息，显示详细进度
                if item.uploadProgress > 0 {
                    // 进度条
                    ProgressView(value: item.uploadProgress)
                        .progressViewStyle(LinearProgressViewStyle())
                    
                    // 进度百分比和大小
                    HStack {
                        Text("\(Int(item.uploadProgress * 100))%")
                            .font(.caption2)
                        Spacer()
                        if !item.uploadedSize.isEmpty && !item.totalSize.isEmpty {
                            Text("\(item.uploadedSize) / \(item.totalSize)")
                                .font(.caption2)
                        }
                    }
                    .foregroundColor(.secondary)
                    
                    // 速度和时间
                    HStack {
                        if !item.uploadSpeed.isEmpty {
                            Text("速度: \(item.uploadSpeed)")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        if !item.elapsedTime.isEmpty {
                            Text("已用: \(item.elapsedTime)")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                    
                    // 预计剩余时间
                    if !item.estimatedTimeRemaining.isEmpty {
                        Text("预计剩余: \(item.estimatedTimeRemaining)")
                            .font(.caption2)
                            .foregroundColor(.blue)
                    }
                }
            }
            
        case .success:
            Label(item.successMessage, systemImage: item.successMessage == "文件已存在" ? "checkmark.circle" : "checkmark.circle.fill")
                .font(.caption)
                .foregroundColor(item.successMessage == "文件已存在" ? .blue : .green)
            
        case .failed(let error):
            VStack(alignment: .leading, spacing: 2) {
                Label("上传失败", systemImage: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundColor(.red)
                
                Text(error)
                    .font(.caption2)
                    .foregroundColor(.red.opacity(0.8))
                    .lineLimit(2)
            }
        }
    }
}

// MARK: - CustomMediaPicker
// 自定义媒体选择器，支持全选功能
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
            
            print("🔍 照片库统计：")
            print("   - 照片数量: \(allPhotos.count)")
            print("   - 视频数量: \(allVideos.count)")
            print("   - 总媒体数: \(allAssets.count)")
            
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
            
            // 🔍 特别检查隐藏和删除的照片
            print("\n🔐 特殊相册检查：")
            let hiddenAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumAllHidden, options: nil)
            if let hidden = hiddenAlbum.firstObject {
                let hiddenCount = PHAsset.fetchAssets(in: hidden, options: nil).count
                print("   - 已隐藏: \(hiddenCount) 个项目")
            }
            
            let recentlyDeletedAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumRecentlyAdded, options: nil)
            if let recentlyAdded = recentlyDeletedAlbum.firstObject {
                let recentlyAddedCount = PHAsset.fetchAssets(in: recentlyAdded, options: nil).count
                print("   - 最近添加: \(recentlyAddedCount) 个项目")
            }
            
            // 检查共享相册
            let sharedAlbums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumCloudShared, options: nil)
            print("   - iCloud 共享相册: \(sharedAlbums.count) 个")
            var sharedCount = 0
            sharedAlbums.enumerateObjects { collection, _, _ in
                let count = PHAsset.fetchAssets(in: collection, options: nil).count
                sharedCount += count
                if count > 0 {
                    print("     • \(collection.localizedTitle ?? "未命名"): \(count) 个")
                }
            }
            print("   - 共享照片总数: \(sharedCount) 个")
            print("")
            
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
            
            await MainActor.run {
                self.allAssets = assets
                print("📸 相册加载完成：共 \(assets.count) 个媒体资源")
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

// MARK: - MediaGridCell
struct MediaGridCell: View {
    let asset: PHAsset
    let thumbnail: UIImage?
    let isSelected: Bool
    let onTap: () -> Void
    
    var body: some View {
        Button(action: onTap) {
            ZStack(alignment: .topTrailing) {
                // 缩略图
                Group {
                    if let thumbnail = thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Rectangle()
                            .fill(Color.gray.opacity(0.3))
                            .overlay(
                                ProgressView()
                                    .scaleEffect(0.8)
                            )
                    }
                }
                .frame(width: UIScreen.main.bounds.width / 3 - 4, height: UIScreen.main.bounds.width / 3 - 4)
                .clipped()
                
                // 媒体类型标识
                VStack {
                    Spacer()
                    HStack {
                        if asset.mediaType == .video {
                            HStack(spacing: 2) {
                                Image(systemName: "video.fill")
                                    .font(.caption2)
                                Text(formatDuration(asset.duration))
                                    .font(.caption2)
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.6))
                            .clipShape(Capsule())
                            .padding(4)
                        }
                        Spacer()
                    }
                }
                
                // 选中标识
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundColor(isSelected ? .blue : .white)
                    .background(
                        Circle()
                            .fill(isSelected ? Color.white : Color.clear)
                            .frame(width: 20, height: 20)
                    )
                    .padding(8)
            }
        }
        .buttonStyle(PlainButtonStyle())
        .overlay(
            RoundedRectangle(cornerRadius: 0)
                .stroke(isSelected ? Color.blue : Color.clear, lineWidth: 3)
        )
    }
    
    private func formatDuration(_ duration: TimeInterval) -> String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}


// MARK: - 环形进度条组件
struct CircularProgressView: View {
    let progress: Double
    let scannedCount: Int
    let totalCount: Int
    
    var body: some View {
        ZStack {
            // 背景圆环（完整的圆）
            Circle()
                .stroke(
                    Color.gray.opacity(0.2),
                    style: StrokeStyle(lineWidth: 10, lineCap: .butt)
                )
            
            // 进度圆环
            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    Color.blue,
                    style: StrokeStyle(lineWidth: 10, lineCap: .butt)
                )
                .rotationEffect(.degrees(-90))
            
            // 中心文本
            VStack(spacing: 4) {
                Text("\(Int(progress * 100))%")
                    .font(.title2)
                    .fontWeight(.bold)
                    .monospacedDigit()
                Text("\(scannedCount) / \(totalCount)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }
        }
        .frame(width: 120, height: 120)
    }
}

// MARK: - AirDrop样式服务器卡片
struct AirDropServerCard: View {
    let server: ServerInfo
    let isSelected: Bool
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            VStack(spacing: 12) {
                // 用户图标
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: isSelected ? [Color.blue, Color.cyan] : [Color.gray.opacity(0.3), Color.gray.opacity(0.1)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 70, height: 70)
                    
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "person.circle.fill")
                        .font(.system(size: 35))
                        .foregroundColor(isSelected ? .white : .gray)
                }
                .overlay(
                    Circle()
                        .stroke(isSelected ? Color.blue : Color.clear, lineWidth: 3)
                )
                
                // 用户名
                Text(server.userName)
                    .font(.subheadline)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundColor(isSelected ? .blue : .primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(height: 44)
            }
            .frame(width: 140, height: 180)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color(.systemBackground))
                    .shadow(color: isSelected ? Color.blue.opacity(0.3) : Color.black.opacity(0.1), radius: isSelected ? 8 : 4, x: 0, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(isSelected ? Color.blue : Color.clear, lineWidth: 2)
            )
        }
        .buttonStyle(PlainButtonStyle())
    }
}


// MARK: - 设置视图
struct SettingsView: View {
    @Binding var maxConcurrentUploads: Int
    @Binding var isPresented: Bool
    
    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("上传设置")) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("并发上传数")
                                .font(.body)
                            Spacer()
                            Stepper("\(maxConcurrentUploads) 个", value: $maxConcurrentUploads, in: 1...10)
                                .font(.body)
                        }
                        
                        Text("同时上传 \(maxConcurrentUploads) 个文件。数值越大速度越快，但占用资源越多。建议范围：3-5个")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 4)
                }
                
                Section(header: Text("说明")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label {
                            Text("并发数太高可能导致内存溢出")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.orange)
                        }
                        
                        Label {
                            Text("建议根据设备性能调整")
                        } icon: {
                            Image(systemName: "info.circle.fill")
                                .foregroundColor(.blue)
                        }
                        
                        Label {
                            Text("默认值为5个")
                        } icon: {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                        }
                    }
                    .font(.caption)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        isPresented = false
                    }
                }
            }
        }
    }
}

// MARK: - View扩展（用于关闭键盘）
extension View {
    func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
