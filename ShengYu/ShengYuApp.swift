import SwiftUI
import WebKit

@main
struct ShengYuApp: App {
    @StateObject private var state = AppState()
    @StateObject private var engine = EngineBridge.shared

    init() {
        // 全局外观：深色语音房风格
        UISettings.configure()
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                // 【根治 iOS 无声】引擎 WebView 铺满屏幕、放在最底层。
                // 关键：必须让 WebKit 认为页面"可见"，否则 AudioContext 被冻结，
                // ScriptProcessorNode 收发回调停摆 → 双向无声、麦圈不动。
                // 它背景透明、被上面不透明的业务 UI 完全遮住，用户看不见；
                // allowsHitTesting(false) 保证它不拦截任何触摸。
                EngineHostView()
                    .environmentObject(engine)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                RootView()
                    .environmentObject(state)
                    .environmentObject(engine)

                // 全局 Toast
                if state.showToast {
                    VStack {
                        Spacer()
                        Text(state.toast)
                            .font(.system(size: 14))
                            .foregroundColor(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(Color.black.opacity(0.78))
                            .cornerRadius(10)
                            .padding(.bottom, 90)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .zIndex(100)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: state.showToast)
        }
    }
}

/// 冷启动过渡页：在引擎恢复登录态期间显示，避免闪现登录页。
struct LaunchView: View {
    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().fill(C.green.opacity(0.15)).frame(width: 92, height: 92)
                Image(systemName: "waveform")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundColor(C.green)
            }
            Text("声域").font(.system(size: 30, weight: .bold)).foregroundColor(C.text)
            ProgressView().tint(C.green).scaleEffect(1.1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(C.bg.ignoresSafeArea())
    }
}

/// 隐藏的 WKWebView 宿主（用 UIViewRepresentable 挂到视图树）
struct EngineHostView: UIViewRepresentable {
    @EnvironmentObject var engine: EngineBridge
    func makeUIView(context: Context) -> UIView {
        return engine.webView
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// 全局 UI 设置
struct UISettings {
    static func configure() {
        UITabBar.appearance().barTintColor = UIColor(hex: "#12162B")
        UITabBar.appearance().tintColor = UIColor(hex: "#5FE3A1")
        UITabBar.appearance().unselectedItemTintColor = UIColor(hex: "#8A93B5")
        UITextField.appearance().tintColor = UIColor(hex: "#5FE3A1")
    }
}

extension UIColor {
    convenience init(hex: String) {
        let h = hex.replacingOccurrences(of: "#", with: "")
        var rgb: UInt64 = 0
        Scanner(string: h).scanHexInt64(&rgb)
        self.init(red: CGFloat((rgb >> 16) & 0xFF)/255,
                  green: CGFloat((rgb >> 8) & 0xFF)/255,
                  blue: CGFloat(rgb & 0xFF)/255, alpha: 1)
    }
}
