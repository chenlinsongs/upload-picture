import Foundation
import Combine

/// 上传设置管理器
/// 管理上传目标文件夹等设置，使用 UserDefaults 持久化
class UploadSettings: ObservableObject {
    
    // MARK: - 单例
    static let shared = UploadSettings()
    
    // MARK: - UserDefaults 键
    private enum Keys {
        static let uploadFolder = "uploadFolder"
        static let uploadFolderName = "uploadFolderName"
        static let lastManualIP = "lastManualIP"
        static let lastManualPort = "lastManualPort"
        static let lastServerInfo = "lastServerInfo"
    }
    
    // MARK: - 发布属性
    
    /// 当前选择的上传文件夹路径（相对路径，空字符串表示根目录）
    @Published var uploadFolder: String {
        didSet {
            UserDefaults.standard.set(uploadFolder, forKey: Keys.uploadFolder)
        }
    }
    
    /// 当前选择的上传文件夹显示名称
    @Published var uploadFolderName: String {
        didSet {
            UserDefaults.standard.set(uploadFolderName, forKey: Keys.uploadFolderName)
        }
    }
    
    /// 上次手动输入的服务器 IP
    @Published var lastManualIP: String {
        didSet {
            UserDefaults.standard.set(lastManualIP, forKey: Keys.lastManualIP)
        }
    }
    
    /// 上次手动输入的服务器端口
    @Published var lastManualPort: String {
        didSet {
            UserDefaults.standard.set(lastManualPort, forKey: Keys.lastManualPort)
        }
    }
    
    /// 上次成功连接的服务器信息
    var lastServerInfo: ServerInfo? {
        get {
            guard let data = UserDefaults.standard.data(forKey: Keys.lastServerInfo) else { return nil }
            return try? JSONDecoder().decode(ServerInfo.self, from: data)
        }
        set {
            if let value = newValue, let data = try? JSONEncoder().encode(value) {
                UserDefaults.standard.set(data, forKey: Keys.lastServerInfo)
            } else {
                UserDefaults.standard.removeObject(forKey: Keys.lastServerInfo)
            }
            objectWillChange.send()
        }
    }
    
    // MARK: - 初始化
    
    private init() {
        self.uploadFolder = UserDefaults.standard.string(forKey: Keys.uploadFolder) ?? ""
        self.uploadFolderName = UserDefaults.standard.string(forKey: Keys.uploadFolderName) ?? "根目录"
        self.lastManualIP = UserDefaults.standard.string(forKey: Keys.lastManualIP) ?? ""
        self.lastManualPort = UserDefaults.standard.string(forKey: Keys.lastManualPort) ?? "50000"
    }
    
    // MARK: - 公共方法
    
    /// 设置上传文件夹
    func setUploadFolder(path: String, name: String) {
        self.uploadFolder = path
        self.uploadFolderName = name
        print("📁 上传文件夹已设置: \(name) (\(path.isEmpty ? "根目录" : path))")
    }
    
    /// 重置为根目录
    func resetToRoot() {
        setUploadFolder(path: "", name: "根目录")
    }
    
    /// 保存上次手动输入的服务器地址
    func saveLastManualInput(ip: String, port: String) {
        self.lastManualIP = ip
        self.lastManualPort = port
        print("💾 已保存手动输入的服务器地址: \(ip):\(port)")
    }
    
    /// 保存上次成功连接的服务器信息
    func saveLastServer(_ server: ServerInfo) {
        self.lastServerInfo = server
        print("💾 已保存上次使用的服务器: \(server.displayName)")
    }
    
    /// 获取当前设置的文件夹显示文本
    var displayText: String {
        if uploadFolder.isEmpty {
            return "根目录"
        }
        return uploadFolderName
    }
}

// MARK: - 文件夹信息模型

struct UploadFolderInfo: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let path: String
    let isRoot: Bool
    let fileCount: Int
    
    init(name: String, path: String, isRoot: Bool = false, fileCount: Int = 0) {
        self.name = name
        self.path = path
        self.isRoot = isRoot
        self.fileCount = fileCount
    }
}

