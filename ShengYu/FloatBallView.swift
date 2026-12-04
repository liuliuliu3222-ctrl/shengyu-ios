import SwiftUI

/// 缩小到悬浮球后的可拖动小球：显示自己的头像，点击回到房间，
/// 长按弹出"退出房间"。房间连接与音频在缩小期间完全保持。
struct FloatBallView: View {
    @EnvironmentObject var state: AppState
    @State private var pos: CGPoint = CGPoint(
        x: UIScreen.main.bounds.width - 52,
        y: UIScreen.main.bounds.height - 190
    )
    @State private var showMenu = false

    private let size: CGFloat = 56
    private var minY: CGFloat { 100 }
    private var maxY: CGFloat { UIScreen.main.bounds.height - size - 90 }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            // 可拖动头像球
            AvatarView(url: state.me.avatar, size: size, placeholder: "🎧")
                .overlay(Circle().stroke(C.green, lineWidth: 2.5))
                .shadow(color: .black.opacity(0.5), radius: 8, x: 0, y: 3)
                .position(pos)
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { v in
                            pos.x = min(max(v.location.x, size / 2 + 8), UIScreen.main.bounds.width - size / 2 - 8)
                            pos.y = min(max(v.location.y, minY), maxY)
                        }
                )
                .onTapGesture { state.restoreFromFloatBall() }
                .onLongPressGesture(minimumDuration: 0.5) { showMenu = true }

            // 右上角小红点提示"在房间中"
            Circle().fill(C.red).frame(width: 12, height: 12)
                .overlay(Circle().stroke(C.bg, lineWidth: 1.5))
                .position(x: pos.x + size / 2 - 6, y: pos.y - size / 2 + 6)
        }
        .confirmationDialog("房间悬浮球", isPresented: $showMenu) {
            Button("回到房间") { state.restoreFromFloatBall() }
            Button("退出房间", role: .destructive) { state.exitRoomFromFloatBall() }
            Button("取消", role: .cancel) {}
        }
    }
}
