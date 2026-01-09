import Foundation
import Combine
import SystemConfiguration
import Network  // 🔥 用于 TCP 端口探测

// MARK: - 服务器发现管理器
class ServerDiscoveryManager: ObservableObject {
    @Published var discoveredServers: [ServerInfo] = []
    @Published var isScanning: Bool = false
    @Published var scanProgress: String = ""
    @Published var scanCompleted: Bool = false
    @Published var scannedIPCount: Int = 0
    @Published var totalIPCount: Int = 0
    
    private let portRange = 50000...50002  // 端口范围（3个端口：50000, 50001, 50002）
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
    
    // 🔥 TCP 端口快速探测（使用 Network 框架，比 HTTP 快很多）
    func checkPortOpen(ip: String, port: Int, timeout: TimeInterval = 0.3) async -> Bool {
        return await withCheckedContinuation { continuation in
            // 使用 NWConnection 进行 TCP 连接探测
            let host = NWEndpoint.Host(ip)
            let nwPort = NWEndpoint.Port(integerLiteral: UInt16(port))
            
            // 创建 TCP 连接参数
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            
            let connection = NWConnection(host: host, port: nwPort, using: parameters)
            
            var hasResumed = false
            let lock = NSLock()
            
            // 设置超时定时器
            let timeoutWorkItem = DispatchWorkItem {
                lock.lock()
                if !hasResumed {
                    hasResumed = true
                    lock.unlock()
                    connection.cancel()
                    continuation.resume(returning: false)
                } else {
                    lock.unlock()
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timeoutWorkItem)
            
            // 监听连接状态
            connection.stateUpdateHandler = { state in
                lock.lock()
                guard !hasResumed else {
                    lock.unlock()
                    return
                }
                
                switch state {
                case .ready:
                    // 连接成功，端口开放
                    hasResumed = true
                    lock.unlock()
                    timeoutWorkItem.cancel()
                    connection.cancel()
                    continuation.resume(returning: true)
                    
                case .failed(_), .cancelled:
                    // 连接失败，端口关闭
                    hasResumed = true
                    lock.unlock()
                    timeoutWorkItem.cancel()
                    connection.cancel()
                    continuation.resume(returning: false)
                    
                case .waiting(let error):
                    // 等待中遇到错误（如连接被拒绝）
                    if case .posix(let posixError) = error {
                        if posixError == .ECONNREFUSED {
                            hasResumed = true
                            lock.unlock()
                            timeoutWorkItem.cancel()
                            connection.cancel()
                            continuation.resume(returning: false)
                            return
                        }
                    }
                    lock.unlock()
                    
                default:
                    lock.unlock()
                }
            }
            
            // 启动连接
            connection.start(queue: DispatchQueue.global(qos: .userInitiated))
        }
    }
    
    // 检查服务器是否存活（先 TCP 探测，再 HTTP 获取信息）
    func checkServer(ip: String, port: Int) async -> ServerInfo? {
        // 🔥 第一步：TCP 快速探测端口是否开放（0.3秒超时）
        let portOpen = await checkPortOpen(ip: ip, port: port, timeout: 0.3)
        
        if !portOpen {
            // 端口未开放，直接返回 nil（非常快）
            return nil
        }
        
        // 🔥 第二步：端口开放，发送 HTTP 请求获取服务器信息
        print("🔌 端口开放: \(ip):\(port)，正在获取服务器信息...")
        
        let urlString = "http://\(ip):\(port)/image/server-info"
        guard let url = URL(string: urlString) else { return nil }
        
        var request = URLRequest(url: url)
        request.timeoutInterval = 2  // HTTP 请求可以稍长一点
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            
            guard let httpResponse = response as? HTTPURLResponse,
                  httpResponse.statusCode == 200 else {
                return nil
            }
            
            // 尝试解析JSON
            var serverInfo: ServerInfo
            do {
                serverInfo = try JSONDecoder().decode(ServerInfo.self, from: data)
            } catch {
                print("❌ JSON解析失败: \(error)")
                return nil
            }
            
            serverInfo.port = String(port)
            
            // 成功找到服务器
            print("🎉 成功连接服务器: \(ip):\(port) - \(serverInfo.computerName)")
            
            return serverInfo
        } catch {
            print("❌ HTTP请求失败: \(ip):\(port) - \(error.localizedDescription)")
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
            
            // 使用并发扫描（带并发控制）- 优先扫描50000端口
            let semaphore = AsyncSemaphore(value: maxConcurrentScans)
            print("🚦 创建新的信号量，并发数: \(maxConcurrentScans)")
            print("🎯 扫描策略：优先扫描端口50000，逐端口扫描所有IP")
            
            // 外层循环端口，内层循环IP - 优先扫描50000端口的所有IP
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
