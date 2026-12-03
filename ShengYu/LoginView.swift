import SwiftUI

struct LoginView: View {
    @EnvironmentObject var state: AppState
    @State private var username = ""
    @State private var password = ""
    @State private var nickname = ""
    @State private var isRegister = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer().frame(height: 80)

            // Logo
            VStack(spacing: 12) {
                ZStack {
                    Circle().fill(C.green.opacity(0.15)).frame(width: 92, height: 92)
                    Image(systemName: "waveform")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundColor(C.green)
                }
                Text("声域").font(.system(size: 32, weight: .bold)).foregroundColor(C.text)
                Text("一起开口，声动全场").font(.system(size: 13)).foregroundColor(C.sub)
            }

            Spacer().frame(height: 48)

            VStack(spacing: 14) {
                field(icon: "person.fill", placeholder: "账号", text: $username)
                field(icon: "lock.fill", placeholder: "密码", text: $password, secure: true)
                if isRegister {
                    field(icon: "face.smiling", placeholder: "昵称", text: $nickname)
                }
            }
            .padding(.horizontal, 32)

            Spacer().frame(height: 24)

            VStack(spacing: 12) {
                PrimaryButton(title: isRegister ? "注册并登录" : "登录", color: C.green) {
                    if isRegister {
                        state.register(username, password, nickname.isEmpty ? username : nickname)
                    } else {
                        state.login(username, password)
                    }
                }
                Button(action: { isRegister.toggle() }) {
                    Text(isRegister ? "已有账号？去登录" : "没有账号？去注册")
                        .font(.system(size: 13)).foregroundColor(C.sub)
                }
            }
            .padding(.horizontal, 32)

            Spacer()

            Button(action: { state.showSettings = true }) {
                HStack(spacing: 4) {
                    Image(systemName: "gearshape").font(.system(size: 12))
                    Text("服务器设置").font(.system(size: 12))
                }
                .foregroundColor(C.sub)
            }
            .padding(.bottom, 30)
            .sheet(isPresented: $state.showSettings) { SettingsView() }
        }
    }

    private func field(icon: String, placeholder: String, text: Binding<String>, secure: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundColor(C.sub).frame(width: 20)
            Group {
                if secure { SecureField(placeholder, text: text) }
                else { TextField(placeholder, text: text) }
            }
            .foregroundColor(C.text)
            .autocapitalization(.none)
            .disableAutocorrection(true)
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
        .background(C.bgCard)
        .cornerRadius(12)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(C.stroke, lineWidth: 1))
    }
}
