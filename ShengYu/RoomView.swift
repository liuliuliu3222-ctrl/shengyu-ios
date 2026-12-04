import SwiftUI

struct RoomView: View {
    @EnvironmentObject var state: AppState
    @State private var showNoticeEdit = false
    @State private var showPublish = false
    @State private var chatText = ""
    // 键盘顶部 Y（屏幕坐标）。初始为屏幕高度表示键盘收起；由键盘 frame 实时驱动。
    @State private var keyboardTopY: CGFloat = UIScreen.main.bounds.height
    // 输入框焦点：键盘弹出时用它隐藏底部功能栏，避免整栏被键盘一起抬高。
    @FocusState private var chatFocused: Bool

    /// 输入框底部应留的 inset：键盘弹出时 = 屏幕高度 - 键盘顶部Y（键盘遮挡的高度）；
    /// 键盘收起时 = 安全区底部（home indicator）。这样输入框底边始终紧贴键盘上沿。
    private func keyboardInset(_ geo: GeometryProxy) -> CGFloat {
        let screenH = UIScreen.main.bounds.height
        if keyboardTopY < screenH - 20 {
            // 键盘弹出：遮挡高度 = 屏幕高度 - 键盘顶部，限制在合理范围防坐标算错顶飞
            return min(max(0, screenH - keyboardTopY), screenH * 0.6)
        }
        return geo.safeAreaInsets.bottom
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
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

                // 主内容：键盘弹出时 header/麦位/聊天区原地不动
                VStack(spacing: 0) {
                    header
                    noticeBar
                    seatStage
                    audienceBar
                    chatPanel
                }
                .padding(.bottom, 74)   // 给底部输入框浮层留位置

                // 输入框浮层：贴 ZStack 底部；键盘弹出时精确抬到键盘正上方，不被遮挡。
                // 用键盘 frame 的 minY（键盘顶部在屏幕坐标的位置）反推 inset，
                // 让输入框底边正好停在键盘顶边——由键盘自身位置驱动，自适应各种输入法高度。
                bottomBar
                    .padding(.bottom, keyboardInset(geo))
            }
        }
        // 【关键】忽略自动避让必须放在最外层（GeometryReader 之外）。
        // 放在内层 ZStack 时，SwiftUI 仍会对 TextField 所在的整个视图树做一次自动避让，
        // 再叠加手动 inset → 输入框被抬两次（"飞到麦位区/往上很多"）。最外层忽略后，
        // 避让 100% 由下面的 keyboardInset 精确控制，输入框紧贴键盘顶部，不会多抬。
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let info = note.userInfo,
                  let frame = info[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            // 记录键盘顶部 Y（屏幕坐标）。frame.minY 即键盘上沿，收起时约等于屏幕高度。
            let top = frame.minY
            withAnimation(.easeOut(duration: 0.16)) { keyboardTopY = top }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.easeOut(duration: 0.16)) { keyboardTopY = UIScreen.main.bounds.height }
        }
        .animation(.easeInOut(duration: 0.18), value: chatFocused)
        .sheet(isPresented: $state.showDiagnose) { DiagnoseSheet() }
        .sheet(item: $state.profilePeer) { p in ProfileSheet(peer: p) }
        .sheet(isPresented: $showNoticeEdit) { NoticeEditSheet() }
        .sheet(isPresented: $showPublish) { PublishSheet() }
        // 设置面板由 MainTabView 统一挂载，避免房间页与大厅页重复弹。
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
            // 发布房间入口（房主可见）：此前 iOS 房间页没有发布功能，
            // 大厅虽有发布按钮，但用户希望在房间里也能直接发布/取消发布。
            if isOwnerOrAdmin() {
                Button { showPublish = true } label: {
                    Text(state.roomPublished ? "已发布" : "发布房间")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(state.roomPublished ? C.green : C.bg)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(state.roomPublished ? C.green.opacity(0.15) : C.green)
                        .cornerRadius(14)
                }
            }
            HStack(spacing: 4) {
                Circle().fill(state.connOK ? C.green : C.gold).frame(width: 6, height: 6)
                Text(state.latencyMs < 0 ? "连接中" : "已连接·\(state.latencyMs)ms")
                    .font(.system(size: 11)).foregroundColor(C.sub)
            }
            // 关闭按钮改为"缩小到悬浮球"：房间连接/音频保持，点悬浮球再回来。
            Button { state.minimizeToFloatBall() } label: {
                Image(systemName: "minus.circle.fill").font(.system(size: 20)).foregroundColor(C.sub)
                    .frame(width: 30, height: 30)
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

    // MARK: - 麦下用户栏：横向条。点头像直接操作；点"N人/麦下"弹出全用户页。
    private var audienceBar: some View {
        let onSeatIds = Set(state.seats.compactMap { $0.id })
        let audience = state.peers.values.filter { !onSeatIds.contains($0.id) }
        return HStack(spacing: 8) {
            // 左侧：麦下用户头像缩略（最多 5 个），点头像直接打开资料卡操作
            HStack(spacing: -8) {
                ForEach(audience.prefix(5), id: \.id) { p in
                    AvatarView(url: p.avatar, size: 24, placeholder: "🐱")
                        .overlay(Circle().stroke(C.bg, lineWidth: 1.5))
                        .onTapGesture { state.profilePeer = p }
                }
            }
            Spacer(minLength: 4)
            // 右侧：点"N人 / 麦下"弹出全用户页
            Button { state.showAudienceList = true } label: {
                VStack(alignment: .trailing, spacing: 0) {
                    Text("\(audience.count)人")
                        .font(.system(size: 12, weight: .semibold)).foregroundColor(C.text)
                    Text("麦下")
                        .font(.system(size: 10)).foregroundColor(C.sub)
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .frame(maxWidth: .infinity)    // 左右贴边：左边到最左、右边到最右
        .background(C.bgCard)
        .cornerRadius(20)              // 四周更圆
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(C.stroke, lineWidth: 1))
        .padding(.horizontal, 12)      // 仅保留贴边的安全间距
        .padding(.top, 22)             // 麦下栏整体下移
        .sheet(isPresented: $state.showAudienceList) { AudienceListSheet() }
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
        .padding(.top, 6)              // 公屏随麦下栏一起略微下移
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
        // 去掉外层那圈背景+描边，只保留输入框自身的一圈，避免"外一圈里一圈"
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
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

// MARK: - 麦下全用户列表页：点"N人/麦下"弹出，点任一用户直接操作
private struct AudienceListSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss

    private var audience: [Peer] {
        let onSeatIds = Set(state.seats.compactMap { $0.id })
        return state.peers.values.filter { !onSeatIds.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                C.bg.ignoresSafeArea()
                if audience.isEmpty {
                    Text("麦下暂时没有用户")
                        .font(.system(size: 13)).foregroundColor(C.sub)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(audience, id: \.id) { p in
                                Button {
                                    dismiss()
                                    state.profilePeer = p
                                } label: {
                                    HStack(spacing: 12) {
                                        AvatarView(url: p.avatar, size: 42, placeholder: "🐱")
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(p.name.isEmpty ? "用户" : p.name)
                                                .font(.system(size: 14, weight: .medium)).foregroundColor(C.text)
                                            Text(p.role == "owner" ? "房主" : (p.role == "admin" ? "管理员" : "成员"))
                                                .font(.system(size: 11)).foregroundColor(C.sub)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 12)).foregroundColor(C.sub)
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                }
                                .buttonStyle(.plain)
                                Divider().background(C.stroke.opacity(0.5)).padding(.leading, 70)
                            }
                        }
                        .padding(.top, 8)
                    }
                }
            }
            .navigationTitle("麦下用户（\(audience.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }.foregroundColor(C.gold)
                }
            }
        }
    }
}

extension AppState {
    // 0 麦也是麦位：房主建房后自动坐 0 麦，必须算作"在麦上"，
    // 否则底部按钮会错误显示为"上麦"，点了反而状态错乱。
    var mySeatIndex: Int { seats.first(where: { $0.id == selfId })?.index ?? -1 }
}
