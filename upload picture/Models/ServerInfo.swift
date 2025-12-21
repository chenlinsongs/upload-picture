import Foundation

// MARK: - 服务器信息模型
struct ServerInfo: Codable, Identifiable, Equatable {
    let hostName: String
    let userHome: String
    let osVersion: String
    let computerName: String
    let success: Bool
    let osArch: String
    var ipAddress: String  // 🔥 改为 var，支持 VPN 场景下使用用户输入的 IP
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



