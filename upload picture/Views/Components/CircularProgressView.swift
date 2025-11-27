import SwiftUI

struct CircularProgressView: View {
    let progress: Double
    let scannedCount: Int
    let totalCount: Int
    
    var body: some View {
        ZStack {
            // 背景圆环（完整的圆）
            Circle()
                .stroke(
                    Color.gray.opacity(0.2),
                    style: StrokeStyle(lineWidth: 10, lineCap: .butt)
                )
            
            // 进度圆环
            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    Color.blue,
                    style: StrokeStyle(lineWidth: 10, lineCap: .butt)
                )
                .rotationEffect(.degrees(-90))
            
            // 中心文本
            VStack(spacing: 4) {
                Text("\(Int(progress * 100))%")
                    .font(.title2)
                    .fontWeight(.bold)
                    .monospacedDigit()
                Text("\(scannedCount) / \(totalCount)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }
        }
        .frame(width: 120, height: 120)
    }
}

