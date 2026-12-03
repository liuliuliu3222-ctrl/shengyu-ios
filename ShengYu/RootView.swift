import SwiftUI

struct RootView: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        Group {
            switch state.screen {
            case .launching: LaunchView()
            case .login:  LoginView()
            case .lobby:  LobbyView()
            case .room:   RoomView()
            case .me:     MeView()
            }
        }
        .background(C.bg.ignoresSafeArea())
    }
}
