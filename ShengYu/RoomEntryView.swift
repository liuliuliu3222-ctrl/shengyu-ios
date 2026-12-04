import SwiftUI

/// 房间 dock 页：用户要的是"显示我的房间号 + 输入房间号进入"。
/// 真正的语音房间是全屏页(RoomView)，不在这里；这里只做进房入口。
struct RoomEntryView: View {
    @EnvironmentObject var state: AppState
    @State private var roomInput = ""
    @State private var showPublish = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {

                    // 我的房间号卡片
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: "waveform.circle.fill")
                                .font(.system(size: 30)).foregroundColor(C.green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("我的房间号").font(.system(size: 13)).foregroundColor(C.sub)
                                Text(state.myRoomCode.isEmpty ? "尚未分配" : state.myRoomCode)
                                    .font(.system(size: 22, weight: .bold)).foregroundColor(C.text)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if !state.myRoomCode.isEmpty {
                                            UIPasteboard.general.string = state.myRoomCode
                                            state.showMsg("房间号已复制")
                                        }
                                    }
                            }
                            Spacer()
                            if !state.myRoomCode.isEmpty {
                                Image(systemName: "doc.on.doc").foregroundColor(C.sub)
                                    .font(.system(size: 14))
                            }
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

                    // 输入房间号进入
                    HStack(spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "number").foregroundColor(C.sub)
                            TextField("输入房间号进入", text: $roomInput)
                                .foregroundColor(C.text)
                                .keyboardType(.numberPad)
                                .autocapitalization(.none)
                                .onSubmit { enterRoom() }
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 46)
                        .background(C.bgCard)
                        .cornerRadius(12)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(C.stroke, lineWidth: 1))

                        Button { enterRoom() } label: {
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
                        .frame(maxWidth: .infinity).padding(.vertical, 40)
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
            .navigationTitle("房间")
            .navigationBarTitleDisplayMode(.inline)
        }
        .sheet(isPresented: $showPublish) { PublishSheet() }
        .onAppear { state.refreshRooms() }
    }

    private func enterRoom() {
        let r = roomInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !r.isEmpty else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        state.checkAndJoin(r)
    }
}
