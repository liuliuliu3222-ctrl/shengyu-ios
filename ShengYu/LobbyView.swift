import SwiftUI

struct LobbyView: View {
    @EnvironmentObject var state: AppState
    @State private var roomInput = ""
    @State private var showPublish = false

    var body: some View {
        // 大厅现在是独立的一页（放在 MainTabView 里），房间已拆成独立 dock 页。
        // 这里只保留大厅内容本身，不再内嵌 TabView / fullScreenCover。
        NavigationStack {
            lobbyContent
                .navigationTitle("声域")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { state.showSettings = true } label: {
                            Image(systemName: "gearshape").foregroundColor(C.sub)
                        }
                    }
                }
        }
        .sheet(isPresented: $showPublish) { PublishSheet() }
        .onAppear { state.refreshRooms() }
    }

    private var lobbyContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {

                // 我的房间卡片
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Image(systemName: "waveform.circle.fill")
                            .font(.system(size: 28)).foregroundColor(C.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("我的房间").font(.system(size: 13)).foregroundColor(C.sub)
                            Text(state.myRoomCode.isEmpty ? "尚未分配" : "房间号 \(state.myRoomCode)")
                                .font(.system(size: 18, weight: .semibold)).foregroundColor(C.text)
                        }
                        Spacer()
                    }
                    HStack(spacing: 10) {
                        PrimaryButton(title: "进入我的房间", color: C.green) {
                            if !state.myRoomCode.isEmpty { state.checkAndJoin(state.myRoomCode) }
                        }
                        Button { showPublish = true } label: {
                            Text(state.roomPublished ? "已发布" : "发布")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(state.roomPublished ? C.bg : C.green)
                                .frame(width: 78, height: 44)
                                .background(state.roomPublished ? C.green : C.green.opacity(0.15))
                                .cornerRadius(11)
                        }
                    }
                }
                .padding(16)
                .background(C.bgCard)
                .cornerRadius(16)
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(C.stroke, lineWidth: 1))

                // 输入房间号
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "number").foregroundColor(C.sub)
                        TextField("输入房间号进入", text: $roomInput)
                            .foregroundColor(C.text)
                            .keyboardType(.numberPad)
                            .autocapitalization(.none)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .background(C.bgCard)
                    .cornerRadius(12)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(C.stroke, lineWidth: 1))

                    Button {
                        if !roomInput.isEmpty { state.checkAndJoin(roomInput) }
                    } label: {
                        Image(systemName: "arrow.right.circle.fill")
                            .font(.system(size: 30)).foregroundColor(C.green)
                    }
                }

                // 房间列表
                HStack {
                    Text("正在进行的房间").font(.system(size: 15, weight: .semibold)).foregroundColor(C.text)
                    Spacer()
                    Button { state.refreshRooms() } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 14)).foregroundColor(C.sub)
                    }
                }

                if state.rooms.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "waveform").font(.system(size: 36)).foregroundColor(C.sub.opacity(0.5))
                        Text("暂时没有发布的房间").font(.system(size: 13)).foregroundColor(C.sub)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 50)
                } else {
                    ForEach(state.rooms) { r in
                        Button { state.checkAndJoin(r.room) } label: {
                            HStack(spacing: 12) {
                                AvatarView(url: "", size: 44, placeholder: "🎧")
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(r.name.isEmpty ? "房间 \(r.room)" : r.name)
                                        .font(.system(size: 15, weight: .medium)).foregroundColor(C.text)
                                    Text("房间号 \(r.room)").font(.system(size: 12)).foregroundColor(C.sub)
                                }
                                Spacer()
                                HStack(spacing: 4) {
                                    Image(systemName: "person.fill").font(.system(size: 11))
                                    Text("\(r.count)").font(.system(size: 12))
                                }
                                .foregroundColor(C.sub)
                            }
                            .padding(14)
                            .background(C.bgCard)
                            .cornerRadius(13)
                            .overlay(RoundedRectangle(cornerRadius: 13).stroke(C.stroke, lineWidth: 1))
                        }
                    }
                }
            }
            .padding(16)
        }
        .scrollContentBackground(.hidden)
    }
}
