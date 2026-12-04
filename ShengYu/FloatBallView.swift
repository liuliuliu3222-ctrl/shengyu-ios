import SwiftUI

/// 缩小到悬浮球后的可拖动小球：显示自己的头像，轻点回到房间，
/// 长按弹出"退出房间"。房间连接与音频在缩小期间完全保持。
struct FloatBallView: View {
    @EnvironmentObject var state: AppState
    @State private var pos: CGPoint = CGPoint(
        x: UIScreen.main.bounds.width - 52,
        y: UIScreen.main.bounds.height - 220
    )
    @State private var showMenu = false
    @State private var dragStart: CGPoint = .zero
    @State private var dragging = false

    private let size: CGFloat = 56

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // 头像球
                AvatarView(url: state.me.avatar, size: size, placeholder: "🎧")
                    .overlay(Circle().stroke(C.green, lineWidth: 2.5))
                    .shadow(color: .black.opacity(0.5), radius: 8, x: 0, y: 3)
                    .frame(width: size, height: size)
                    .position(pos)
                    // 拖动 + 轻点统一用 DragGesture：位移超过阈值算拖动，否则算轻点回房间。
                    // minimumDistance:0 让轻点也进入手势；用 translation 累加避免 .position 坐标系陷阱。
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                if !dragging { dragStart = pos; dragging = true }
                                if abs(v.translation.width) > 6 || abs(v.translation.height) > 6 {
                                    pos.x = min(max(dragStart.x + v.translation.width, size / 2 + 8),
                                                geo.size.width - size / 2 - 8)
                                    pos.y = min(max(dragStart.y + v.translation.height, 100),
                                                geo.size.height - size - 96)
                                }
                            }
                            .onEnded { v in
                                dragging = false
                                if abs(v.translation.width) < 8 && abs(v.translation.height) < 8 {
                                    state.restoreFromFloatBall()
                                }
                            }
                    )
                    // 用 simultaneousGesture 挂长按，避免与上面的 DragGesture 相互抢占导致拖动失效。
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.5)
                            .onEnded { _ in showMenu = true }
                    )

                // 右上角"在房间中"红点
                Circle().fill(C.red).frame(width: 12, height: 12)
                    .overlay(Circle().stroke(C.bg, lineWidth: 1.5))
                    .position(x: pos.x + size / 2 - 6, y: pos.y - size / 2 + 6)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        // GeometryReader 撑满整个 overlay，保证 .position 使用屏幕坐标而非小球局部坐标。
        .ignoresSafeArea()
        .confirmationDialog("房间悬浮球", isPresented: $showMenu) {
            Button("回到房间") { state.restoreFromFloatBall() }
            Button("退出房间", role: .destructive) { state.exitRoomFromFloatBall() }
            Button("取消", role: .cancel) {}
        }
    }
}
