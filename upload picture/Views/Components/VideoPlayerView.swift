import SwiftUI
import AVKit

struct VideoPlayerView: UIViewControllerRepresentable {
    let url: URL
    
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }
    
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        let player = AVPlayer(url: url)
        controller.player = player
        controller.showsPlaybackControls = true
        
        // 保存 player 引用到 coordinator，以便后续清理
        context.coordinator.player = player
        
        // 自动循环播放
        let observer = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem,
            queue: .main
        ) { _ in
            player.seek(to: .zero)
            player.play()
        }
        
        // 保存观察者引用
        context.coordinator.loopObserver = observer
        
        return controller
    }
    
    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        // 不需要更新
    }
    
    /// 🔥 关键：视图销毁时停止播放并清理资源
    static func dismantleUIViewController(_ uiViewController: AVPlayerViewController, coordinator: Coordinator) {
        // 停止播放
        coordinator.player?.pause()
        coordinator.player?.replaceCurrentItem(with: nil)
        
        // 移除通知观察者
        if let observer = coordinator.loopObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        
        print("🛑 VideoPlayerView: 播放器已停止并清理")
    }
    
    /// Coordinator 用于保存需要清理的资源
    class Coordinator {
        var player: AVPlayer?
        var loopObserver: NSObjectProtocol?
    }
}

// MARK: - VideoTransferable
