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
    
    // MARK: - 初始化
    
    private init() {
        self.uploadFolder = UserDefaults.standard.string(forKey: Keys.uploadFolder) ?? ""
        self.uploadFolderName = UserDefaults.standard.string(forKey: Keys.uploadFolderName) ?? "根目录"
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

