import SwiftUI
import Photos
import PhotosUI
import AVKit

struct LivePhotoView: UIViewRepresentable {
    let livePhoto: PHLivePhoto
    
    func makeUIView(context: Context) -> UIView {
        // 🔥 使用容器视图来正确控制布局
        let containerView = UIView()
        containerView.backgroundColor = .clear
        
        let livePhotoView = PHLivePhotoView()
        livePhotoView.livePhoto = livePhoto
        livePhotoView.contentMode = .scaleAspectFit
        livePhotoView.translatesAutoresizingMaskIntoConstraints = false
        
        containerView.addSubview(livePhotoView)
        
        // 🔥 使用 Auto Layout 让 PHLivePhotoView 填满容器
        NSLayoutConstraint.activate([
            livePhotoView.topAnchor.constraint(equalTo: containerView.topAnchor),
            livePhotoView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            livePhotoView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            livePhotoView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor)
        ])
        
        livePhotoView.startPlayback(with: .hint)
        
        return containerView
    }
    
    func updateUIView(_ uiView: UIView, context: Context) {
        // 找到 PHLivePhotoView 并更新
        if let livePhotoView = uiView.subviews.first as? PHLivePhotoView {
            livePhotoView.livePhoto = livePhoto
            livePhotoView.contentMode = .scaleAspectFit
        }
    }
}
