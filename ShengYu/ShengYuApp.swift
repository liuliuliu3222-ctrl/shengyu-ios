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
                RootView()
                    .environmentObject(state)
                    .environmentObject(engine)

                // 引擎 WebView 隐藏挂载（保留在视图树，避免被释放）
                // 必须禁用点击测试，否则它仍可能拦截 SwiftUI 界面的触摸事件。
                EngineHostView()
                    .environmentObject(engine)
                    .frame(width: 1, height: 1)
                    .opacity(0.001)
                    .allowsHitTesting(false)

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
