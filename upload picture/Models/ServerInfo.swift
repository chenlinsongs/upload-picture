import Foundation

// MARK: - 服务器信息模型
struct ServerInfo: Identifiable, Codable, Hashable {
    // 服务器唯一标识（通常是 MAC 地址或其他唯一ID）
    var id: String
    
    // IP 地址
    var ipAddress: String
    
    // 端口号（解码后需要手动设置）
    var port: String
    
    // 电脑名称
    var computerName: String
    
    // 用户名
    var userName: String
    
    // 显示名称（组合计算属性）
    var displayName: String {
        if userName.isEmpty {
            return computerName
        }
        return "\(userName) 的 \(computerName)"
    }
    
    // 自定义 CodingKeys 以匹配服务器返回的 JSON 字段名
    enum CodingKeys: String, CodingKey {
        case id
        case ipAddress
        case port
        case computerName
        case userName
    }
    
    // 自定义解码器，处理可选字段
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        // id 可能来自服务器，也可能需要生成
        if let decodedId = try? container.decode(String.self, forKey: .id) {
            self.id = decodedId
        } else {
            self.id = UUID().uuidString
        }
        
        self.ipAddress = try container.decodeIfPresent(String.self, forKey: .ipAddress) ?? ""
        self.port = try container.decodeIfPresent(String.self, forKey: .port) ?? "49153"
        self.computerName = try container.decodeIfPresent(String.self, forKey: .computerName) ?? "未知电脑"
        self.userName = try container.decodeIfPresent(String.self, forKey: .userName) ?? ""
    }
    
    // 手动初始化器
    init(id: String = UUID().uuidString, ipAddress: String, port: String = "49153", computerName: String = "未知电脑", userName: String = "") {
        self.id = id
        self.ipAddress = ipAddress
        self.port = port
        self.computerName = computerName
        self.userName = userName
    }
    
    // Hashable 实现
    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(port)
    }
    
    static func == (lhs: ServerInfo, rhs: ServerInfo) -> Bool {
        return lhs.id == rhs.id && lhs.port == rhs.port
    }
}
