import SwiftUI

/// 声域配色（与安卓壳子一致）
enum C {
    static let bg      = Color(hex: "#0E1224")
    static let bgCard  = Color(hex: "#1A2036")
    static let bgCard2 = Color(hex: "#222A45")
    static let stroke  = Color(hex: "#2E3859")
    static let text    = Color(hex: "#F2F4FB")
    static let sub     = Color(hex: "#9AA3C4")
    static let green   = Color(hex: "#5FE3A1")
    static let blue    = Color(hex: "#5B9DFF")
    static let gold    = Color(hex: "#FFC766")
    static let red     = Color(hex: "#FF6B6B")
    static let purple  = Color(hex: "#A78BFA")
}

extension Color {
    init(hex: String) {
        let h = hex.replacingOccurrences(of: "#", with: "")
        var rgb: UInt64 = 0
        Scanner(string: h).scanHexInt64(&rgb)
        self.init(red: Double((rgb >> 16) & 0xFF)/255,
                  green: Double((rgb >> 8) & 0xFF)/255,
                  blue: Double(rgb & 0xFF)/255)
    }
}

/// 把服务端返回的图片地址补全为可直接加载的绝对 URL。
/// 服务端头像/背景是相对路径（如 /avatars/xxx?v=123），直接交给 AsyncImage
/// 会因缺少域名而加载失败，一直显示默认动物头像。这里统一拼上当前服务器地址。
func absoluteMediaURL(_ raw: String) -> URL? {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !s.isEmpty else { return nil }
    if s.hasPrefix("http://") || s.hasPrefix("https://") {
        return URL(string: s)
    }
    // 相对路径：用当前引擎服务器域名补全
    var base = EngineBridge.shared.serverUrl
    if let q = base.firstIndex(of: "?") { base = String(base[..<q]) }
    while base.hasSuffix("/") { base.removeLast() }
    let path = s.hasPrefix("/") ? s : ("/" + s)
    return URL(string: base + path)
}

/// 头像（网络或本地默认）
struct AvatarView: View {
    let url: String
    let size: CGFloat
    var placeholder: String = "🐱"
    var body: some View {
        Group {
            if let u = absoluteMediaURL(url) {
                AsyncImage(url: u) { phase in
                    switch phase {
                    case .success(let img):
                        // 图片加载完成后直接铺满圆形，不再叠加 emoji 占位，避免"动物头像底"透出。
                        img.resizable().scaledToFill()
                    case .failure:
                        Text(placeholder).font(.system(size: size * 0.5))
                    default:
                        // 【修复】加载过程中显示纯色占位，而不是动物 emoji。
                        // 跳麦时旧的动物占位头像会先闪现再被真人头像替换，就是这里 default 分支
                        // 显示 placeholder 造成的；改成中性纯色后不再闪动物头像。
                        Color.clear
                    }
                }
            } else {
                Text(placeholder).font(.system(size: size * 0.5))
            }
        }
        .frame(width: size, height: size)
        .background(C.bgCard2)
        .clipShape(Circle())
    }
}

/// 说话波浪（两圈错相位脉动，完整圆，不裁剪）
struct WaveView: View {
    let level: Int
    let size: CGFloat
    @State private var phase: CGFloat = 0
    private let timer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            if level > 8 {
                ForEach(0..<2) { k in
                    Circle()
                        .stroke(C.green.opacity(0.55), lineWidth: 2.5)
                        .scaleEffect(scale(for: k))
                        .animation(.linear(duration: 0.05), value: phase)
                }
            }
        }
        .frame(width: size, height: size)
        .onReceive(timer) { _ in phase = (phase + 0.04).truncatingRemainder(dividingBy: 1) }
    }

    private func scale(for k: Int) -> CGFloat {
        let p = (phase + CGFloat(k) * 0.5).truncatingRemainder(dividingBy: 1)
        return 0.62 + 0.33 * p
    }
}

/// 角色标签（房主/管理员）
struct RoleBadge: View {
    let role: String
    var body: some View {
        if role == "owner" || role == "admin" {
            Text(role == "owner" ? "房主" : "管理")
                .font(.system(size: 9, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(role == "owner" ? C.gold : C.blue)
                .cornerRadius(4)
        }
    }
}

/// 主按钮
struct PrimaryButton: View {
    let title: String
    let color: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(color)
                .cornerRadius(12)
        }
    }
}
