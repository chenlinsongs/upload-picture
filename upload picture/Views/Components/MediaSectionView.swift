import SwiftUI

struct MediaSectionView: View {
    let files: [FileSystemItem]
    let viewModel: ServerBrowserViewModel
    let onSelectFile: (FileSystemItem) -> Void
    
    private let columns = [
        GridItem(.flexible()),
        GridItem(.flexible()),
        GridItem(.flexible())
    ]
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("图片和视频 (\(files.count))")
                .font(.headline)
                .padding(.horizontal, 4)
            
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(files) { file in
                    MediaCard(file: file, viewModel: viewModel)
                        .onTapGesture {
                            onSelectFile(file)
                        }
                }
            }
        }
    }
}

struct MediaCard: View {
    let file: FileSystemItem
    let viewModel: ServerBrowserViewModel
    
    var body: some View {
        ZStack {
            // 缩略图
            if let thumbnail = file.thumbnailImage {
                thumbnail
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else if file.isLoading {
                ProgressView()
            } else {
                Color.gray.opacity(0.2)
                Image(systemName: file.typeIcon)
                    .font(.largeTitle)
                    .foregroundColor(.gray)
            }
            
            // 视频标记
            if file.type == .video {
                VStack {
                    Spacer()
                    HStack {
                        Image(systemName: "play.fill")
                            .font(.caption)
                        if let duration = file.duration {
                            Text(formatDuration(duration))
                                .font(.caption)
                        }
                    }
                    .padding(4)
                    .background(Color.black.opacity(0.6))
                    .foregroundColor(.white)
                    .cornerRadius(4)
                    .padding(4)
                }
            }
            
            // Live Photo标记
            if file.type == .livePhoto {
                VStack {
                    HStack {
                        Spacer()
                        Image(systemName: "livephoto")
                            .font(.caption)
                            .padding(4)
                            .background(Color.black.opacity(0.6))
                            .foregroundColor(.white)
                            .cornerRadius(4)
                            .padding(4)
                    }
                    Spacer()
                }
            }
        }
        .frame(height: 120)
        .clipped()
        .cornerRadius(8)
        .onAppear {
            // 🆕 懒加载：只在卡片出现时才加载缩略图
            viewModel.loadThumbnailForFile(file)
        }
    }
    
    private func formatDuration(_ seconds: Double) -> String {
        let minutes = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d:%02d", minutes, secs)
    }
}


