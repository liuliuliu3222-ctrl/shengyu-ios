import SwiftUI

struct RootView: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        Group {
            switch state.screen {
            case .launching: LaunchView()
            case .login:  LoginView()
            case .lobby, .room, .me:
                // 大厅 / 房间 / 我的 是并列的三个独立 dock 页。
                MainTabView()
            }
        }
        .background(C.bg.ignoresSafeArea())
        // 【修复】真正的语音房间用全屏页展示，不带底部 dock 栏。
        // 只有"在房间里(screen==.room)"且未缩小到悬浮球时才 present。
        // 缩小到悬浮球 → showFloatBall=true → 自动 dismiss，露出下面的 dock 页 + 悬浮球。
        // 点悬浮球恢复 → showFloatBall=false → 全屏房间重新出现。
        .fullScreenCover(isPresented: Binding(
            get: { state.screen == .room && !state.showFloatBall },
            set: { presented in
                if !presented { state.minimizeToFloatBall() }
            }
        )) {
            RoomView()
        }
        .overlay {
            if state.showFloatBall { FloatBallView() }
        }
    }
}

/// 三页独立 dock：大厅 / 房间(入口页) / 我的
struct MainTabView: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        TabView(selection: $state.selectedTab) {
            LobbyView()
                .tabItem { Label("大厅", systemImage: "house.fill") }
                .tag(0)

            // 房间 dock 页 = 入口页：显示我的房间号 + 输入房间号进入 + 房间列表。
            // 进房后房间本身是全屏页(RootView 的 fullScreenCover)，不在这个 tab 里。
            RoomEntryView()
                .tabItem { Label("房间", systemImage: "waveform.circle.fill") }
                .tag(1)

            NavigationStack {
                MeView()
                    .navigationTitle("我的")
            }
            .tabItem { Label("我的", systemImage: "person.fill") }
            .tag(2)
        }
        // 设置面板统一挂在这一层：房间页与大厅页都会触发 showSettings，
        // 若各自挂一个 sheet 会重复弹出。放父层只弹一次。
        .sheet(isPresented: $state.showSettings) { SettingsView() }
    }
}
