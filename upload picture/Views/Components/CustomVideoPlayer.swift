import SwiftUI
import AVKit

/// 自定义视频播放器（带播放/暂停控制）
struct CustomVideoPlayer: View {
    let player: AVPlayer
    
    @State private var isPlaying = false
    @State private var showControls = true
    @State private var hideControlsTask: Task<Void, Never>?
    
    var body: some View {
        ZStack {
            // 视频播放器
            VideoPlayer(player: player)
                .ignoresSafeArea()
                .onTapGesture {
                    toggleControls()
                }
            
            // 播放/暂停控制
            if showControls {
                VStack {
                    Spacer()
                    
                    HStack(spacing: 40) {
                        Spacer()
                        
                        // 播放/暂停按钮
                        Button {
                            togglePlayPause()
                        } label: {
                            Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                .font(.system(size: 60))
                                .foregroundColor(.white)
                                .shadow(radius: 10)
                        }
                        
                        Spacer()
                    }
                    .padding(.bottom, 100)
                }
                .background(
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.3)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .transition(.opacity)
            }
        }
        .onAppear {
            setupPlayer()
        }
        .onDisappear {
            player.pause()
            hideControlsTask?.cancel()
        }
    }
    
    private func setupPlayer() {
        // 监听播放状态
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem,
            queue: .main
        ) { _ in
            isPlaying = false
            showControls = true
        }
        
        // 自动播放
        player.play()
        isPlaying = true
        
        // 3秒后自动隐藏控制
        scheduleHideControls()
    }
    
    private func togglePlayPause() {
        if isPlaying {
            player.pause()
        } else {
            player.play()
        }
        isPlaying.toggle()
        
        // 操作后3秒隐藏控制
        scheduleHideControls()
    }
    
    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.3)) {
            showControls.toggle()
        }
        
        if showControls {
            scheduleHideControls()
        }
    }
    
    private func scheduleHideControls() {
        hideControlsTask?.cancel()
        
        hideControlsTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000) // 3秒
            
            if !Task.isCancelled {
                await MainActor.run {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        showControls = false
                    }
                }
            }
        }
    }
}



