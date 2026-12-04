import SwiftUI

/// 缩小到悬浮球后的可拖动小球：显示自己的头像，轻点回到房间，
/// 拖到屏幕底部即可关闭房间（退出）。房间连接与音频在缩小期间完全保持。
struct FloatBallView: View {
    @EnvironmentObject var state: AppState
    @State private var pos: CGPoint = CGPoint(
        x: UIScreen.main.bounds.width - 52,
        y: UIScreen.main.bounds.height - 220
    )
    @State private var dragStart: CGPoint = .zero
    @State private var dragging = false
    @State private var overCloseZone = false

    private let size: CGFloat = 56

    var body: some View {
        GeometryReader { geo in
            // 底部"拖到这里关闭房间"区域：底部 130pt 高。
            let closeZoneTop = geo.size.height - 130
            ZStack {
                // 关闭提示区（拖动中且进入该区域时高亮）
                VStack(spacing: 6) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 30))
                    Text("松开关闭房间").font(.system(size: 13, weight: .semibold))
                }
                .foregroundColor(overCloseZone ? .white : C.sub.opacity(0.5))
                .frame(maxWidth: .infinity)
                .frame(height: 130)
                .background(overCloseZone ? C.red.opacity(0.85) : C.bgCard.opacity(0.6))
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .padding(.horizontal, 24)
                .position(x: geo.size.width / 2, y: geo.size.height - 65)
                .opacity(dragging ? 1 : 0)

                // 头像球
                AvatarView(url: state.me.avatar, size: size, placeholder: "🎧")
                    .overlay(Circle().stroke(overCloseZone ? C.red : C.green, lineWidth: 2.5))
                    .shadow(color: .black.opacity(0.5), radius: 8, x: 0, y: 3)
                    .frame(width: size, height: size)
                    .scaleEffect(overCloseZone ? 1.15 : 1)
                    .animation(.easeOut(duration: 0.15), value: overCloseZone)
                    .position(pos)
                    // 拖动 + 轻点统一用 DragGesture：位移超过阈值算拖动，否则算轻点回房间。
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                if !dragging { dragStart = pos; dragging = true }
                                if abs(v.translation.width) > 6 || abs(v.translation.height) > 6 {
                                    pos.x = min(max(dragStart.x + v.translation.width, size / 2 + 8),
                                                geo.size.width - size / 2 - 8)
                                    // 【修复】允许一路拖到屏幕最底部（不再留 96pt 死区）。
                                    pos.y = min(max(dragStart.y + v.translation.height, 100),
                                                geo.size.height - size / 2 - 12)
                                    overCloseZone = pos.y >= closeZoneTop
                                }
                            }
                            .onEnded { v in
                                dragging = false
                                if overCloseZone {
                                    // 拖到底部松手 → 关闭房间
                                    state.exitRoomFromFloatBall()
                                } else if abs(v.translation.width) < 8 && abs(v.translation.height) < 8 {
                                    // 轻点（几乎无位移）→ 回到房间
                                    state.restoreFromFloatBall()
                                }
                                overCloseZone = false
                            }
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
    }
}
