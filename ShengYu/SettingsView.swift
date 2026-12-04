import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var engine: EngineBridge
    @Environment(\.dismiss) var dismiss
    @State private var server = ""
    @State private var code = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("服务器地址").font(.system(size: 13)).foregroundColor(C.sub)
                        TextField("https://...", text: $server)
                            .foregroundColor(C.text).autocapitalization(.none).disableAutocorrection(true)
                            .padding(12).background(C.bgCard).cornerRadius(10)
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(C.stroke, lineWidth: 1))
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("访问码 (sharecode)").font(.system(size: 13)).foregroundColor(C.sub)
                        TextField("选填", text: $code)
                            .foregroundColor(C.text).autocapitalization(.none).disableAutocorrection(true)
                            .padding(12).background(C.bgCard).cornerRadius(10)
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(C.stroke, lineWidth: 1))
                    }
                    Button {
                        engine.serverUrl = server
                        engine.shareCode = code
                        dismiss()
                    } label: {
                        Text("保存并重连引擎").font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white).frame(maxWidth: .infinity).frame(height: 44)
                            .background(C.green).cornerRadius(11)
                    }

                    Divider().background(C.stroke)

                    // 音频诊断
                    Button { state.diagnose(); dismiss() } label: {
                        HStack {
                            Image(systemName: "stethoscope").foregroundColor(C.green)
                            Text("音频诊断").foregroundColor(C.text)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundColor(C.sub)
                        }
                        .padding(14).background(C.bgCard).cornerRadius(12)
                    }
                    Button { state.toggleEar(); dismiss() } label: {
                        HStack {
                            Image(systemName: "ear").foregroundColor(C.purple)
                            Text(state.earMonitor ? "关闭耳返" : "开启耳返").foregroundColor(C.text)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundColor(C.sub)
                        }
                        .padding(14).background(C.bgCard).cornerRadius(12)
                    }
                    // 回声消除开关：音频为 48k PCM16 裸流，无压缩、无降噪。
                    // 开 AEC 会让系统切 voiceChat 链（轻微音质处理），关则全程无损。
                    Button { state.toggleEchoCancellation() } label: {
                        HStack {
                            Image(systemName: "waveform.path.ecg").foregroundColor(state.echoCancellation ? C.green : C.sub)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("回声消除").font(.system(size: 14)).foregroundColor(C.text)
                                Text(state.echoCancellation ? "已开（系统处理，音质轻微处理）" : "已关（48k 无损、无降噪）")
                                    .font(.system(size: 11)).foregroundColor(C.sub)
                            }
                            Spacer()
                            Image(systemName: state.echoCancellation ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(state.echoCancellation ? C.green : C.sub)
                        }
                        .padding(14).background(C.bgCard).cornerRadius(12)
                    }
                    Button { state.uploadRoomBg(""); dismiss() } label: {
                        HStack {
                            Image(systemName: "photo").foregroundColor(C.blue)
                            Text("恢复默认房间背景").foregroundColor(C.text)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundColor(C.sub)
                        }
                        .padding(14).background(C.bgCard).cornerRadius(12)
                    }
                }
                .padding(16)
            }
            .scrollContentBackground(.hidden)
            .background(C.bg)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }.foregroundColor(C.green)
                }
            }
        }
        .onAppear { server = engine.serverUrl; code = engine.shareCode }
    }
}

struct EditProfileSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    @State private var nick = ""
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                TextField("昵称", text: $nick).foregroundColor(C.text)
                    .padding(12).background(C.bgCard).cornerRadius(10)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(C.stroke, lineWidth: 1))
                Button { state.updateProfile(nick, state.me.avatar); dismiss() } label: {
                    Text("保存").font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                        .frame(maxWidth: .infinity).frame(height: 44).background(C.green).cornerRadius(11)
                }
                Spacer()
            }.padding(16).background(C.bg)
            .navigationTitle("编辑资料").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("取消"){dismiss()}.foregroundColor(C.sub) } }
        }
        .onAppear { nick = state.me.nickname }
    }
}

struct PublishSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                TextField("房间名称", text: $name).foregroundColor(C.text)
                    .padding(12).background(C.bgCard).cornerRadius(10)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(C.stroke, lineWidth: 1))
                Text("发布后房间会出现在大厅列表").font(.system(size: 12)).foregroundColor(C.sub)
                Button { state.publish(true, name); dismiss() } label: {
                    Text(state.roomPublished ? "更新房间信息" : "发布房间")
                        .font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                        .frame(maxWidth: .infinity).frame(height: 44).background(C.green).cornerRadius(11)
                }
                // 已发布时提供取消发布入口（房间内、大厅共用同一面板）
                if state.roomPublished {
                    Button { state.publish(false, name); dismiss() } label: {
                        Text("取消发布")
                            .font(.system(size: 14, weight: .medium)).foregroundColor(C.red)
                            .frame(maxWidth: .infinity).frame(height: 42)
                            .background(C.red.opacity(0.12)).cornerRadius(11)
                    }
                }
                Spacer()
            }.padding(16).background(C.bg)
            .navigationTitle("发布房间").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成"){dismiss()}.foregroundColor(C.sub) } }
            .onAppear { name = state.roomName }
        }
    }
}

struct DiagnoseSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                Text(state.diagnoseText).font(.system(size: 12, design: .monospaced))
                    .foregroundColor(C.text).frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }.background(C.bg)
            .navigationTitle("音频诊断").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成"){dismiss()}.foregroundColor(C.green) } }
        }
    }
}

struct ProfileSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    let peer: Peer
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                AvatarView(url: peer.avatar, size: 72, placeholder: "🐱")
                Text(peer.name).font(.system(size: 18, weight: .semibold)).foregroundColor(C.text)
                RoleBadge(role: peer.role)

                if isOwnerOrAdmin() && peer.id != state.selfId {
                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            Button { state.mute(peer.id, on: !peer.mic); dismiss() } label: {
                                Text(peer.mic ? "禁麦" : "解麦").font(.system(size: 13)).foregroundColor(C.gold)
                                    .padding(.horizontal, 12).padding(.vertical, 8).background(C.gold.opacity(0.12)).cornerRadius(8)
                            }
                            Button { state.ban(peer.id, on: !peer.chatBanned); dismiss() } label: {
                                Text(peer.chatBanned ? "解禁言" : "禁言").font(.system(size: 13)).foregroundColor(C.red)
                                    .padding(.horizontal, 12).padding(.vertical, 8).background(C.red.opacity(0.12)).cornerRadius(8)
                            }
                            Button { state.kick(peer.id); dismiss() } label: {
                                Text("移出").font(.system(size: 13)).foregroundColor(C.red)
                                    .padding(.horizontal, 12).padding(.vertical, 8).background(C.red.opacity(0.12)).cornerRadius(8)
                            }
                        }
                        HStack(spacing: 10) {
                            Button { state.assignSeat(peer.id, firstEmptySeat()); dismiss() } label: {
                                Text("抱上麦").font(.system(size: 13)).foregroundColor(C.green)
                                    .padding(.horizontal, 12).padding(.vertical, 8).background(C.green.opacity(0.12)).cornerRadius(8)
                            }
                            Button { state.removeSeat(peer.id); dismiss() } label: {
                                Text("抱下麦").font(.system(size: 13)).foregroundColor(C.blue)
                                    .padding(.horizontal, 12).padding(.vertical, 8).background(C.blue.opacity(0.12)).cornerRadius(8)
                            }
                            Button { state.setRole(peer.id, role: peer.role == "admin" ? "member" : "admin"); dismiss() } label: {
                                Text(peer.role == "admin" ? "撤管理员" : "设管理员").font(.system(size: 13)).foregroundColor(C.purple)
                                    .padding(.horizontal, 12).padding(.vertical, 8).background(C.purple.opacity(0.12)).cornerRadius(8)
                            }
                        }
                    }
                }
                Spacer()
            }.padding(20).background(C.bg)
            .navigationTitle("用户资料").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("关闭"){dismiss()}.foregroundColor(C.sub) } }
        }
    }
    private func isOwnerOrAdmin() -> Bool { state.myRole == "owner" || state.myRole == "admin" }
    private func firstEmptySeat() -> Int {
        for i in 1..<9 { if state.seats[i].id == nil { return i } }
        return 1
    }
}

/// 房间公告编辑（房主/管理员）：输入后走引擎 setNotice 实时广播 + HTTP 持久化。
struct NoticeEditSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                TextField("输入房间公告（最多60字）", text: $text, axis: .vertical)
                    .foregroundColor(C.text)
                    .lineLimit(1...3)
                    .padding(12)
                    .background(C.bgCard)
                    .cornerRadius(10)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(C.stroke, lineWidth: 1))

                Button {
                    let t = String(text.prefix(60))
                    state.setNotice(t.isEmpty ? AppState.defaultNotice : t)
                    dismiss()
                } label: {
                    Text("保存公告").font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white).frame(maxWidth: .infinity).frame(height: 44)
                        .background(C.green).cornerRadius(11)
                }

                Button {
                    state.setNotice("")
                    dismiss()
                } label: {
                    Text("恢复默认欢迎语").font(.system(size: 13)).foregroundColor(C.sub)
                }

                Spacer()
            }
            .padding(16)
            .background(C.bg)
            .navigationTitle("编辑公告")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("取消") { dismiss() }.foregroundColor(C.sub)
                }
            }
        }
        .onAppear {
            text = state.notice == AppState.defaultNotice ? "" : state.notice
        }
    }
}
