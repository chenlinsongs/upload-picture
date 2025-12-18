import SwiftUI

struct SettingsView: View {
    @Binding var maxConcurrentUploads: Int
    @Binding var isPresented: Bool
    @State private var showingCacheManagement = false
    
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
                
                // 缓存管理入口
                Section(header: Text("缓存管理")) {
                    Button(action: {
                        showingCacheManagement = true
                    }) {
                        HStack {
                            Label("缓存管理", systemImage: "externaldrive")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundColor(.secondary)
                                .font(.caption)
                        }
                        .foregroundColor(.primary)
                    }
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
            .sheet(isPresented: $showingCacheManagement) {
                CacheManagementView()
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
