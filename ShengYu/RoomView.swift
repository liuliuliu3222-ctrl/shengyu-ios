import SwiftUI

struct RoomView: View {
    @EnvironmentObject var state: AppState
    @State private var showNoticeEdit = false
    @State private var chatText = ""
    @State private var audienceExpanded = false
    // 输入框焦点：键盘弹出时用它隐藏底部功能栏，避免整栏被键盘一起抬高。
    @FocusState private var chatFocused: Bool

    var body: some View {
        ZStack {
            // 房间背景（可上传）——用 absoluteMediaURL 补全相对路径
            if let u = absoluteMediaURL(state.roomBgURL) {
                AsyncImage(url: u) { img in
                    if case .success(let image) = img { image.resizable().scaledToFill().ignoresSafeArea() }
                    else { C.bg.ignoresSafeArea() }
                }
                Color.black.opacity(0.45).ignoresSafeArea()
            } else {
                C.bg.ignoresSafeArea()
            }

            VStack(spacing: 0) {
                header
                noticeBar
                seatStage
                audienceBar
                chatPanel
                // 底部栏：输入框在左、功能按钮在右，同一行。
                // 键盘弹出时隐藏右侧按钮，输入框自然停在键盘上方，功能栏不被一起抬高。
                bottomBar
            }
        }
        .animation(.easeInOut(duration: 0.18), value: chatFocused)
        .sheet(isPresented: $state.showDiagnose) { DiagnoseSheet() }
        .sheet(item: $state.profilePeer) { p in ProfileSheet(peer: p) }
        .sheet(isPresented: $showNoticeEdit) { NoticeEditSheet() }
        // 【修复】房间页此前漏接设置面板，导致点"更多"没有任何反应。
        .sheet(isPresented: $state.showSettings) { SettingsView() }
    }

    // MARK: - 顶部
    private var header: some View {
        HStack(spacing: 10) {
            AvatarView(url: ownerAvatar(), size: 38, placeholder: "👑")
            VStack(alignment: .leading, spacing: 2) {
                Text(state.roomName.isEmpty ? "声域房间" : state.roomName)
                    .font(.system(size: 16, weight: .semibold)).foregroundColor(C.text)
                Text("房间ID: \(state.roomCode)").font(.system(size: 11)).foregroundColor(C.sub)
            }
            Spacer()
            HStack(spacing: 4) {
                Circle().fill(state.connOK ? C.green : C.gold).frame(width: 6, height: 6)
                Text(state.latencyMs < 0 ? "连接中" : "已连接·\(state.latencyMs)ms")
                    .font(.system(size: 11)).foregroundColor(C.sub)
            }
            Button { state.leaveRoomToLobby() } label: {
                Image(systemName: "xmark").font(.system(size: 15)).foregroundColor(C.sub)
                    .frame(width: 30, height: 30).background(C.bgCard.opacity(0.8)).cornerRadius(15)
            }
        }
        .padding(.horizontal, 14).padding(.top, 8)
    }

    // MARK: - 公告栏
    private var noticeBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "megaphone.fill").font(.system(size: 12)).foregroundColor(C.gold)
            Text(state.notice).font(.system(size: 12)).foregroundColor(C.gold).lineLimit(1)
            Spacer()
            if isOwnerOrAdmin() {
                Button { showNoticeEdit = true } label: {
                    Image(systemName: "pencil").font(.system(size: 11)).foregroundColor(C.sub)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(C.gold.opacity(0.08)).cornerRadius(8)
        .padding(.horizontal, 14).padding(.top, 10)
    }

    // MARK: - 麦位舞台
    private var seatStage: some View {
        VStack(spacing: 16) {
            // 0麦（主麦）
            HStack { Spacer(); seatCell(state.seats[0], size: 66); Spacer() }

            // 1-4 麦
            HStack(spacing: 6) {
                ForEach(1...4, id: \.self) { i in seatCell(state.seats[i], size: 50) }
            }
            // 5-8 麦
            HStack(spacing: 6) {
                ForEach(5...8, id: \.self) { i in seatCell(state.seats[i], size: 50) }
            }
        }
        .padding(.top, 14)
    }

    // MARK: - 麦下用户栏：参考样式的横向折叠条（右侧显示"N人 / 麦下"）
    private var audienceBar: some View {
        let onSeatIds = Set(state.seats.compactMap { $0.id })
        let audience = state.peers.values.filter { !onSeatIds.contains($0.id) }
        return VStack(spacing: 6) {
            Button { withAnimation(.easeInOut(duration: 0.18)) { audienceExpanded.toggle() } } label: {
                HStack(spacing: 10) {
                    // 左侧：麦下用户头像缩略（最多 5 个）
                    if audience.isEmpty {
                        Spacer()
                    } else {
                        HStack(spacing: -8) {
                            ForEach(audience.prefix(5), id: \.id) { p in
                                AvatarView(url: p.avatar, size: 26, placeholder: "🐱")
                                    .overlay(Circle().stroke(C.bg, lineWidth: 1.5))
                            }
                        }
                        Spacer()
                    }
                    // 右侧：人数 + "麦下"
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("\(audience.count)人")
                            .font(.system(size: 13, weight: .semibold)).foregroundColor(C.text)
                        Text("麦下")
                            .font(.system(size: 10)).foregroundColor(C.sub)
                    }
                    Image(systemName: audienceExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11)).foregroundColor(C.sub)
                }
                .padding(.horizontal, 14)
                .frame(height: 46)
                .background(C.bgCard)
                .cornerRadius(12)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(C.stroke, lineWidth: 1))
            }
            .buttonStyle(.plain)

            // 展开后显示完整麦下成员列表
            if audienceExpanded {
                if audience.isEmpty {
                    Text("暂时没有麦下用户")
                        .font(.system(size: 11)).foregroundColor(C.sub.opacity(0.7))
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 8)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(audience, id: \.id) { p in
                                VStack(spacing: 5) {
                                    AvatarView(url: p.avatar, size: 40, placeholder: "🐱")
                                        .overlay(Circle().stroke(C.stroke, lineWidth: 1))
                                    Text(p.name.isEmpty ? "用户" : p.name)
                                        .font(.system(size: 10)).foregroundColor(C.text)
                                        .lineLimit(1).frame(width: 44)
                                }
                                .onTapGesture { state.profilePeer = p }
                            }
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 6)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private func seatCell(_ seat: Seat, size: CGFloat) -> some View {
        let isSelf = seat.id == state.selfId
        return VStack(spacing: 5) {
            ZStack {
                WaveView(level: seat.level, size: size + 24)
                AvatarView(url: seat.avatar, size: size, placeholder: seat.id == nil ? "+" : "🐱")
                    .overlay(
                        Circle().stroke(seat.level > 8 ? C.green : C.stroke, lineWidth: seat.level > 8 ? 2 : 1)
                    )
                if seat.id == nil {
                    Image(systemName: "plus").font(.system(size: 18)).foregroundColor(C.sub)
                }
                if seat.id != nil && !seat.mic {
                    Image(systemName: "mic.slash.fill").font(.system(size: 11)).foregroundColor(C.red)
                        .offset(x: size/2 - 4, y: size/2 - 4)
                }
            }
            .frame(width: size + 24, height: size + 24)
            .contentShape(Circle())
            .onTapGesture {
                if let sid = seat.id, let p = state.peers[sid] { state.profilePeer = p }
                else if seat.id == nil { state.takeSeat(seat.index) }
            }

            HStack(spacing: 2) {
                RoleBadge(role: seat.role)
                Text(seat.id == nil ? "\(seat.index)麦" : seat.name)
                    .font(.system(size: 11)).foregroundColor(seat.id == nil ? C.sub : C.text)
                    .lineLimit(1)
            }
            .frame(width: size + 20)
        }
    }

    // MARK: - 公屏
    private var chatPanel: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(state.chats) { m in
                        HStack(alignment: .top, spacing: 6) {
                            if m.system {
                                Text(m.text).font(.system(size: 12)).foregroundColor(C.gold)
                            } else {
                                Text(m.name + "：").font(.system(size: 12)).foregroundColor(C.blue)
                                + Text(m.text).font(.system(size: 12)).foregroundColor(C.text)
                            }
                            Spacer(minLength: 0)
                        }
                        .id(m.id)
                    }
                }
                .padding(.horizontal, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: state.chats.count) { _, _ in
                if let last = state.chats.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
        .padding(.horizontal, 16)
    }

    // MARK: - 底部栏：输入框在左，功能按钮（关麦/扬声器/更多）在右，同一行
    private var bottomBar: some View {
        HStack(spacing: 8) {
            // 输入框（缩小，占据剩余宽度）
            HStack(spacing: 6) {
                TextField("说点什么…", text: $chatText)
                    .foregroundColor(C.text)
                    .font(.system(size: 13))
                    .frame(height: 38)
                    .focused($chatFocused)
                    .onSubmit { sendChat() }
                // 发送按钮只在键盘弹出时显示
                if chatFocused {
                    Button { sendChat() } label: {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 14)).foregroundColor(chatText.isEmpty ? C.sub : C.green)
                    }
                    .disabled(chatText.isEmpty)
                    .transition(.opacity.combined(with: .scale))
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(C.bgCard)
            .cornerRadius(19)
            .overlay(RoundedRectangle(cornerRadius: 19).stroke(C.stroke, lineWidth: 1))

            // 右侧功能按钮：键盘弹出时隐藏，只留输入框
            if !chatFocused {
                bottomIcon(icon: state.micOn ? "mic.fill" : "mic.slash.fill",
                           color: state.micOn ? C.green : C.red) { state.toggleMic() }
                bottomIcon(icon: state.deafen ? "speaker.slash.fill" : "speaker.wave.2.fill",
                           color: state.deafen ? C.red : C.blue) { state.toggleDeafen() }
                bottomIcon(icon: "ellipsis.circle.fill", color: C.gold) { state.showSettings = true }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(C.bgCard.opacity(0.92))
        .cornerRadius(22)
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(C.stroke, lineWidth: 1))
        .padding(.horizontal, 12)
        .padding(.bottom, 16)
    }

    private func bottomIcon(icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 19))
                .foregroundColor(color)
                .frame(width: 38, height: 38)
                .background(C.bgCard2)
                .cornerRadius(19)
        }
    }

    private func sendChat() {
        let t = chatText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        state.sendChat(t)
        chatText = ""
        chatFocused = false   // 发送后收起键盘，功能按钮随即恢复
    }

    private func ownerAvatar() -> String {
        state.peers.values.first(where: { $0.role == "owner" })?.avatar ?? state.me.avatar
    }
    private func isOwnerOrAdmin() -> Bool { state.myRole == "owner" || state.myRole == "admin" }
    private func firstEmptySeat() -> Int {
        for i in 1..<9 { if state.seats[i].id == nil { return i } }
        return 1
    }
}

extension AppState {
    // 0 麦也是麦位：房主建房后自动坐 0 麦，必须算作"在麦上"，
    // 否则底部按钮会错误显示为"上麦"，点了反而状态错乱。
    var mySeatIndex: Int { seats.first(where: { $0.id == selfId })?.index ?? -1 }
}
