import Foundation

/// 面包屑项
struct Breadcrumb: Identifiable {
    let id = UUID()
    let name: String
    let path: String
    let isRoot: Bool
}

/// 浏览器状态
struct BrowserState {
    var selectedRoot: MediaRoot?
    var currentPath: String = "/"
    var pathHistory: [String] = ["/"]
    var items: [FileSystemItem] = []
    var isLoading: Bool = false
    var errorMessage: String?
    
    // 是否在根目录
    var isAtRoot: Bool {
        currentPath == "/" || currentPath.isEmpty
    }
    
    // 完整显示路径
    var displayPath: String {
        guard let root = selectedRoot else { return "" }
        if isAtRoot {
            return root.name
        }
        return "\(root.name)\(currentPath)"
    }
    
    // 生成面包屑
    var breadcrumbs: [Breadcrumb] {
        var crumbs: [Breadcrumb] = []
        
        // 根目录
        if let root = selectedRoot {
            crumbs.append(Breadcrumb(
                name: root.name,
                path: "/",
                isRoot: true
            ))
        }
        
        // 子路径
        if !isAtRoot {
            let segments = currentPath.split(separator: "/")
            var accumulatedPath = ""
            for segment in segments {
                accumulatedPath += "/\(segment)"
                crumbs.append(Breadcrumb(
                    name: String(segment),
                    path: accumulatedPath,
                    isRoot: false
                ))
            }
        }
        
        return crumbs
    }
    
    // 分离文件夹和文件
    var folders: [FileSystemItem] {
        items.filter { $0.isFolder }
    }
    
    var files: [FileSystemItem] {
        items.filter { $0.isMediaFile }
    }
}




