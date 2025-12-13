import SwiftUI

struct RootCard: View {
    let root: MediaRoot
    
    var body: some View {
        HStack(spacing: 16) {
            // 图标或封面
            if let coverImage = root.coverImage {
                coverImage
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 80, height: 80)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                Image(systemName: root.icon)
                    .font(.system(size: 40))
                    .foregroundColor(.blue)
                    .frame(width: 80, height: 80)
                    .background(Color.blue.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            
            // 信息
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(root.name)
                        .font(.headline)
                    
                    if root.readonly {
                        Image(systemName: "lock.fill")
                            .font(.caption)
                            .foregroundColor(.orange)
                    }
                }
                
                if let description = root.description {
                    Text(description)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                
                HStack(spacing: 12) {
                    if let count = root.itemCount {
                        Label("\(count) 项", systemImage: "photo.stack")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    
                    if root.totalSize != nil {
                        Label(root.formattedSize, systemImage: "externaldrive")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            
            Spacer()
            
            // 箭头
            Image(systemName: "chevron.right")
                .foregroundColor(.secondary)
        }
        .padding()
        .background(Color(.systemBackground))
        .cornerRadius(12)
        .shadow(color: Color.black.opacity(0.1), radius: 4, x: 0, y: 2)
    }
}

