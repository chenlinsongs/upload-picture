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
    var port: String = ""
    
    enum CodingKeys: String, CodingKey {
        case hostName, userHome, osVersion, computerName, success, osArch
        case ipAddress, osName, userName, timestamp, port
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hostName = try container.decode(String.self, forKey: .hostName)
        userHome = try container.decode(String.self, forKey: .userHome)
        osVersion = try container.decode(String.self, forKey: .osVersion)
        computerName = try container.decode(String.self, forKey: .computerName)
        success = try container.decode(Bool.self, forKey: .success)
        osArch = try container.decode(String.self, forKey: .osArch)
        ipAddress = try container.decode(String.self, forKey: .ipAddress)
        osName = try container.decode(String.self, forKey: .osName)
        userName = try container.decode(String.self, forKey: .userName)
        timestamp = try container.decode(Int64.self, forKey: .timestamp)
        port = try container.decodeIfPresent(String.self, forKey: .port) ?? ""
    }
    
    // 显示名称
    var displayName: String {
        return "\(computerName) (\(ipAddress):\(port))"
    }
    
    static func == (lhs: ServerInfo, rhs: ServerInfo) -> Bool {
        return lhs.ipAddress == rhs.ipAddress && lhs.port == rhs.port
    }
}



