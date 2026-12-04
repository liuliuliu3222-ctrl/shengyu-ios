import SwiftUI

struct RootView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var engine: EngineBridge
    var body: some View {
        Group {
            switch state.screen {
            case .launching: LaunchView()
            case .login:  LoginView()
            case .lobby, .room, .me:
                // 大厅 / 房间 / 我的 是并列的三个独立 dock 页。
                // 房间不再是"大厅弹出来的全屏页"，而是底部栏里独立的一页。
                MainTabView()
            }
        }
        .background(C.bg.ignoresSafeArea())
        .overlay {
            // 缩小到悬浮球：盖在主界面之上，可拖动，点击回房间
            if state.showFloatBall {
                FloatBallView()
            }
        }
    }
}

/// 三页独立 dock：大厅 / 房间 / 我的
struct MainTabView: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        TabView(selection: $state.selectedTab) {
            LobbyView()
                .tabItem { Label("大厅", systemImage: "house.fill") }
                .tag(0)

            // 房间独立一页：在房间里显示 RoomView；否则显示引导页
            RoomTabView()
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
        // 手动切回"房间"tab 时自动收起悬浮球（房间页已可见，无需再显示球）
        .onChange(of: state.selectedTab) { _, tab in
            if tab == 1 { state.showFloatBall = false }
        }
    }
}

/// 房间 tab 容器：进房后就是房间页，否则提示去大厅进入
struct RoomTabView: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        Group {
            if state.screen == .room {
                RoomView()
            } else {
                NavigationStack {
                    ZStack {
                        C.bg.ignoresSafeArea()
                        VStack(spacing: 18) {
                            Image(systemName: "waveform.circle.fill")
                                .font(.system(size: 56)).foregroundColor(C.green.opacity(0.7))
                            Text("还没有进入房间").font(.system(size: 17, weight: .semibold)).foregroundColor(C.text)
                            Text("去大厅进入你的房间，或输入房间号").font(.system(size: 13)).foregroundColor(C.sub)
                            Button {
                                state.selectedTab = 0
                            } label: {
                                Text("前往大厅").font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(C.bg).padding(.horizontal, 24).frame(height: 40)
                                    .background(C.green).cornerRadius(12)
                            }
                        }
                    }
                    .navigationTitle("房间")
                    .navigationBarTitleDisplayMode(.inline)
                }
            }
        }
    }
}
