import SwiftUI

struct FolderSectionView: View {
    let folders: [FileSystemItem]
    let onSelectFolder: (FileSystemItem) -> Void
    
    private let columns = [
        GridItem(.flexible()),
        GridItem(.flexible())
    ]
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("文件夹 (\(folders.count))")
                .font(.headline)
                .padding(.horizontal, 4)
            
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(folders) { folder in
                    FolderCard(folder: folder)
                        .onTapGesture {
                            onSelectFolder(folder)
                        }
                }
            }
        }
    }
}

struct FolderCard: View {
    let folder: FileSystemItem
    
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "folder.fill")
                .font(.system(size: 50))
                .foregroundColor(.blue)
                .frame(height: 80)
            
            Text(folder.name)
                .font(.subheadline)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            
            if let count = folder.itemCount {
                Text("\(count) 项")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(12)
    }
}

