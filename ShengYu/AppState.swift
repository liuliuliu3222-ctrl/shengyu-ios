import Foundation
import SwiftUI
import Combine

/// 全局状态：接收引擎事件，驱动所有 SwiftUI 界面。
final class AppState: ObservableObject {

    static let shared = AppState()

    // 导航
    // launching：冷启动过渡态。先显示启动页，等引擎恢复登录态后再决定去大厅还是登录，
    // 避免"闪一下登录页再自动进大厅"。
    enum Screen { case launching, login, lobby, room, me }
    @Published var screen: Screen = .launching

    // 底部 dock 栏当前页：0=大厅 1=房间 2=我的。
    // 房间是大厅/我的之外的独立一页，进房后自动切到这里。
    @Published var selectedTab: Int = 0
    // 缩小到悬浮球：房间连接与音频保持，仅把房间页收起为可点击的悬浮球。
    @Published var showFloatBall: Bool = false

    // 认证 / 资料
    @Published var token: String = UserDefaults.standard.string(forKey: "sy_token") ?? ""
    @Published var me = UserInfo()
    @Published var myRole: String = "member"
    @Published var myRoomCode: String = UserDefaults.standard.string(forKey: "sy_roomcode") ?? ""

    // 大厅
    @Published var rooms: [RoomInfo] = []

    // 房间
    static let defaultNotice = "欢迎进入房间，见到你真开心～"

    @Published var roomCode: String = ""
    @Published var roomName: String = ""
    @Published var notice: String = AppState.defaultNotice
    @Published var roomBgURL: String = ""
    @Published var roomPublished: Bool = false
    @Published var selfId: String = ""
    @Published var peers: [String: Peer] = [:]
    @Published var seats: [Seat] = (0..<9).map { Seat(index: $0) }
    @Published var chats: [ChatMessage] = []
    @Published var latencyMs: Int = -1
    @Published var connOK: Bool = false

    // 麦 / 音量
    @Published var micOn: Bool = false
    @Published var forceMuted: Bool = false
    @Published var deafen: Bool = false
    @Published var earMonitor: Bool = false
    @Published var volume: Int = 80
    // 回声消除：默认关（无损音质），可在设置里开启（系统 voiceChat + AEC）
    @Published var echoCancellation: Bool = UserDefaults.standard.bool(forKey: "sy_aec")

    // UI 提示
    @Published var toast: String = ""
    @Published var showToast: Bool = false
    @Published var diagnoseText: String = ""
    @Published var showDiagnose: Bool = false
    @Published var profilePeer: Peer? = nil     // 点头像弹出的资料卡
    @Published var showSettings: Bool = false
    @Published var showAudienceList: Bool = false   // 麦下全用户列表页

    private var toastWork: DispatchWorkItem?
    private let engine = EngineBridge.shared
    private var cancellable: AnyCancellable?

    init() {
        cancellable = engine.$engineReady.receive(on: DispatchQueue.main).sink { [weak self] ready in
            if ready { self?.onEngineReady() }
        }
        engine.onEvent = { [weak self] event, json in
            DispatchQueue.main.async { self?.handle(event, parseJSON(json)) }
        }
        // 同步引擎里持久化的回声消除开关到 UI
        engine.call("getEchoCancellation()")
    }

    private func onEngineReady() {
        if !token.isEmpty {
            // 恢复本地 token 到引擎，再用它拉取用户信息；
            // 是否进入大厅由 onMe 的成功回调决定（token 失效则回登录页）。
            engine.call("restore(\(Self.js(token)))")
            engine.call("me()")
        } else {
            // 没有本地登录态：直接进入登录页（不发 me，避免无谓请求）
            screen = .login
        }
        // 超时兜底：引擎页面若因网络等原因迟迟不回调，不能永远卡在启动页。
        // 有 token 时乐观进大厅（引擎稍后仍会按 me 结果纠正），无 token 去登录页。
        let hadToken = !token.isEmpty
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let s = self, s.screen == .launching else { return }
            s.screen = hadToken ? .lobby : .login
            if hadToken { s.engine.call("listRooms()") }
        }
    }

    private static func js(_ s: String) -> String { EngineBridge.jsStr(s) }

    // MARK: - 事件分发
    private func handle(_ event: String, _ o: [String: Any]) {
        switch event {

        case "onEngineReady": break

        case "onAuth":
            if o["ok"] as? Bool == true,
               let t = o["token"] as? String,
               let u = o["user"] as? [String: Any] {
                token = t
                UserDefaults.standard.set(t, forKey: "sy_token")
                applyUser(u)
                toLobby()
                engine.call("listRooms()")
            } else {
                showMsg("认证失败：\(o["error"] as? String ?? "")")
            }

        case "onRestored":
            // token 已恢复到引擎；进入大厅交给 onEngineReady 里已发出的 me() 回调处理。
            break

        case "onMe":
            if o["ok"] as? Bool == true, let u = o["user"] as? [String: Any] {
                applyUser(u)
                // 冷启动 token 有效 → 直接进大厅（launching/login 都覆盖）。
                if !token.isEmpty && (screen == .launching || screen == .login) {
                    toLobby()
                    engine.call("listRooms()")
                }
            } else {
                // token 失效：清掉本地登录态，回到登录页
                token = ""
                UserDefaults.standard.removeObject(forKey: "sy_token")
                screen = .login
            }

        case "onAuthFailed":
            // WS 连接阶段发现 token 失效：清登录态回登录页并提示
            token = ""
            UserDefaults.standard.removeObject(forKey: "sy_token")
            if screen == .room { leaveRoomToLobby() }
            screen = .login
            showMsg(o["msg"] as? String ?? "登录已失效，请重新登录")

        case "onTokenRenewed":
            // 引擎自动续期了 token：落盘保存，避免下次冷启动用了过期 token
            if let t = o["token"] as? String, !t.isEmpty {
                token = t
                UserDefaults.standard.set(t, forKey: "sy_token")
            }
            if let u = o["user"] as? [String: Any] { applyUser(u) }

        case "onProfile":
            if o["ok"] as? Bool == true {
                if let u = o["user"] as? [String: Any] { applyUser(u) }
                showMsg("资料已保存")
            } else { showMsg("保存失败：\(o["error"] as? String ?? "")") }

        case "onAvatar":
            if o["ok"] as? Bool == true {
                if let u = o["user"] as? [String: Any] { applyUser(u) }
                showMsg("头像已更新")
            } else { showMsg("头像上传失败") }

        case "onLoggedOut":
            token = ""
            UserDefaults.standard.removeObject(forKey: "sy_token")
            screen = .login

        case "onRooms":
            if let arr = o["rooms"] as? [[String: Any]] {
                rooms = arr.compactMap { r in
                    guard let room = r["room"] as? String else { return nil }
                    return RoomInfo(room: room,
                                    name: r["name"] as? String ?? "",
                                    count: (r["count"] as? NSNumber)?.intValue ?? 0,
                                    owner: r["owner"] as? String ?? "")
                }
            }

        case "onRoomCheck":
            if o["exists"] as? Bool == true {
                if let room = o["room"] as? String { doJoin(room) }
            } else {
                showMsg("房间不存在，请确认房间号是否正确")
            }

        case "onRoomBg":
            roomBgURL = o["url"] as? String ?? ""

        case "onRoomBgUploaded":
            if o["ok"] as? Bool == true {
                roomBgURL = o["url"] as? String ?? ""
                showMsg((roomBgURL.isEmpty) ? "已恢复默认背景" : "房间背景已更新")
            } else { showMsg("背景上传失败") }

        case "onNotice":
            // 房间未设置公告时服务端返回空串，此时显示默认欢迎语而不是空白。
            let t = o["text"] as? String ?? ""
            notice = t.isEmpty ? AppState.defaultNotice : t

        case "onJoined":
            selfId = o["selfId"] as? String ?? ""
            myRole = o["role"] as? String ?? "member"
            roomPublished = o["published"] as? Bool ?? false
            roomCode = o["room"] as? String ?? roomCode
            if let rn = o["roomName"] as? String, !rn.isEmpty { roomName = rn }
            latencyMs = -1
            applyMembers(o["members"] as? [[String: Any]])
            applySeats(o["seats"] as? [Any])
            screen = .room
            // 进房后把底部 dock 切到"房间"独立一页，并收起悬浮球
            selectedTab = 1
            showFloatBall = false
            engine.activateAudioSession()
            engine.startAudioKeepAlive()
            engine.call("ping()")
            engine.call("getNotice(\(Self.js(roomCode)))")
            engine.call("getRoomBg(\(Self.js(roomCode)))")

        case "onJoinError":
            showMsg("进房失败：\(o["error"] as? String ?? "")")

        case "onJoinDenied":
            showMsg(o["msg"] as? String ?? "无法进入房间")
            toLobby()

        case "onPong":
            if let r = o["role"] as? String, !r.isEmpty { myRole = r }
            if let ps = o["seats"] as? [Any] { applySeats(ps) }

        case "onPeerJoined":
            if let p = o["peer"] as? [String: Any] {
                let peer = parsePeer(p)
                peers[peer.id] = peer
            }

        case "onPeerLeft":
            if let id = o["id"] as? String { peers.removeValue(forKey: id) }

        case "onRoomState":
            if let rn = o["roomName"] as? String, !rn.isEmpty { roomName = rn }
            if let r = o["myRole"] as? String { myRole = r }
            applyMembers(o["members"] as? [[String: Any]])
            applySeats(o["seats"] as? [Any])

        case "onSeatState":
            if let ps = o["seats"] as? [Any] { applySeats(ps) }

        case "onMicUpdate":
            if let id = o["id"] as? String {
                let on = o["on"] as? Bool ?? false
                // 同步 peers（资料卡/成员列表用）
                if var p = peers[id] {
                    p.mic = on
                    peers[id] = p
                }
                // 【关键】同步麦位状态：麦位图标读的是 seat.mic，
                // 不同步会导致"别人明明开着麦，iOS 麦位仍显示闭麦图标"。
                if let idx = seats.firstIndex(where: { $0.id == id }) {
                    seats[idx].mic = on
                }
                // 房主/管理员对本人执行禁麦/开麦时，同步权威状态到本地
                if id == selfId {
                    micOn = on
                }
            }

        case "onPublish":
            roomPublished = o["on"] as? Bool ?? false
            if let rn = o["roomName"] as? String, !rn.isEmpty { roomName = rn }
            showMsg(roomPublished ? "房间已发布，大厅可见" : "已取消发布，大厅不再显示")
            engine.call("listRooms()")

        case "onYouAreOwner":
            myRole = "owner"
            showMsg("你已成为房主")

        case "onForceMuted":
            forceMuted = o["on"] as? Bool ?? false
            micOn = forceMuted ? false : micOn
            showMsg(forceMuted ? "你被房主禁麦，无法自行开麦" : "房主解除了你的禁麦")

        case "onChatBanned":
            if let reason = o["reason"] as? String, !reason.isEmpty { showMsg(reason) }
            else { showMsg(o["on"] as? Bool == true ? "你被禁言，无法发言" : "已解除你的禁言") }

        case "onMicState":
            // 引擎是麦克风的唯一权威。必须无条件采纳引擎回传的 on，
            // 否则当引擎因"未上麦/被禁麦"拒绝开麦时，iOS 本地 toggle 过的 micOn
            // 会与引擎实际状态不一致，表现为"点了开麦却一直打不开"。
            if let on = o["on"] as? Bool { micOn = on }
            if let locked = o["locked"] as? Bool { forceMuted = locked }
            if let onSeat = o["onSeat"] as? Bool, !onSeat { micOn = false }

        case "onSeatChanged":
            let kicked = o["kicked"] as? Bool ?? false
            let idx = (o["index"] as? NSNumber)?.intValue ?? -1
            showMsg(kicked ? (idx < 0 ? "你被抱下麦了" : "你原来的麦位被占用")
                           : "\(o["by"] as? String ?? "房主") 抱你上了 \(idx) 麦")

        case "onEarMonitor":
            earMonitor = o["on"] as? Bool ?? false
            showMsg(earMonitor ? "耳返已开启（请戴耳机）" : "耳返已关闭")

        case "onEchoCancellation":
            echoCancellation = o["on"] as? Bool ?? false
            showMsg(echoCancellation ? "回声消除已开启（音质可能有轻微处理）" : "回声消除已关闭，音质无损")

        case "onDeafen":
            if let on = o["on"] as? Bool { deafen = on }

        case "onVolume":
            if let v = o["v"] as? NSNumber { volume = v.intValue }

        case "onYouAreMember":
            myRole = "member"

        case "onAudioResumed":
            break

        case "onKicked":
            showMsg("你被 \(o["by"] as? String ?? "房主") 移出房间")
            leaveRoomToLobby()

        case "onLeft":
            leaveRoomToLobby()

        case "onChat":
            chats.append(ChatMessage(name: o["name"] as? String ?? "",
                                     text: o["text"] as? String ?? "",
                                     system: o["system"] as? Bool ?? false,
                                     selfSend: o["self"] as? Bool ?? false))
            if chats.count > 200 { chats.removeFirst(chats.count - 200) }

        case "onLevels":
            if let lv = o["levels"] as? [String: NSNumber] {
                // 引擎上报的自己的电平 key 是 "self"，不是 selfId；
                // 用 selfId 查永远查不到 → 自己说话麦圈不动。这里单独取 "self"。
                let selfLevel = (lv["self"] as? NSNumber)?.intValue ?? 0
                for (idx, var seat) in seats.enumerated() {
                    if let sid = seat.id {
                        let val = (sid == selfId) ? selfLevel : (lv[sid]?.intValue ?? 0)
                        seat.level = val
                    } else {
                        seat.level = 0
                    }
                    seats[idx] = seat
                }
            }

        case "onRtt":
            latencyMs = (o["ms"] as? NSNumber)?.intValue ?? -1

        case "onConnState":
            connOK = o["ws"] as? Bool ?? false

        case "onMySeat", "onSeatChangedAck":
            break

        case "onToast":
            showMsg(o["msg"] as? String ?? "")

        case "onDiagnose":
            diagnoseText = formatDiagnose(o)
            showDiagnose = true

        default:
            break
        }
    }

    // MARK: - 数据解析
    private func applyUser(_ u: [String: Any]) {
        if let n = u["nickname"] as? String { me.nickname = n }
        if let a = u["avatar"] as? String { me.avatar = a }
        if let un = u["username"] as? String { me.username = un }
        if let rc = u["roomCode"] as? String, !rc.isEmpty {
            me.roomCode = rc
            myRoomCode = rc
            UserDefaults.standard.set(rc, forKey: "sy_roomcode")
        }
        // 【修复跳麦头像 bug】上传新头像后 onAvatar/onMe 会更新 me.avatar，
        // 但 peers[selfId] 与 seats 里"自己"那格仍是旧头像（默认动物图）。
        // 跳麦时先按旧 seat/peer 渲染出动物头像，再等异步刷新，就出现"先动物后真人"。
        // 这里在资料变化时立刻把最新头像/昵称同步到 peers 与 seats，杜绝闪烁。
        syncSelfIdentity()
    }

    /// 把自己的最新头像/昵称同步到 peers 与所有属于自己的麦位。
    private func syncSelfIdentity() {
        guard !selfId.isEmpty else { return }
        if var p = peers[selfId] {
            var changed = false
            if !me.avatar.isEmpty, p.avatar != me.avatar { p.avatar = me.avatar; changed = true }
            if !me.nickname.isEmpty, p.name != me.nickname { p.name = me.nickname; changed = true }
            if changed { peers[selfId] = p }
        }
        for i in seats.indices where seats[i].id == selfId {
            if !me.avatar.isEmpty, seats[i].avatar != me.avatar { seats[i].avatar = me.avatar }
            if !me.nickname.isEmpty, seats[i].name != me.nickname { seats[i].name = me.nickname }
        }
    }

    private func parsePeer(_ p: [String: Any]) -> Peer {
        Peer(id: p["id"] as? String ?? UUID().uuidString,
             name: p["name"] as? String ?? "",
             avatar: p["avatar"] as? String ?? "",
             role: p["role"] as? String ?? "member",
             userId: p["userId"] as? String ?? "",
             mic: p["mic"] as? Bool ?? false,
             chatBanned: p["chatBanned"] as? Bool ?? false)
    }

    /// 引擎的 onJoined.members 不包含自己（engine.js 里跳过了 selfId），
    /// 所以在收到成员/座位后，把自己补进 peers，保证麦位能显示自己的名字和头像。
    private func ensureSelfPeer() {
        guard !selfId.isEmpty, peers[selfId] == nil else { return }
        peers[selfId] = Peer(id: selfId,
                             name: me.nickname.isEmpty ? "我" : me.nickname,
                             avatar: me.avatar,
                             role: myRole,
                             userId: me.username,
                             mic: micOn,
                             chatBanned: false)
    }

    private func applyMembers(_ arr: [[String: Any]]?) {
        guard let arr = arr else { return }
        var m: [String: Peer] = [:]
        for x in arr {
            let p = parsePeer(x)
            m[p.id] = p
            if p.id == selfId { myRole = p.role }
        }
        peers = m
        ensureSelfPeer()
    }

    /// 服务端/引擎下发的 seats 是字符串 ID 数组（如 ["id1", null, "id2", ...]），
    /// 不是对象数组。这里同时兼容字符串元素和对象元素，避免解析失败导致所有麦位为空。
    private func applySeats(_ arr: [Any]?) {
        guard let arr = arr else { return }
        var newSeats = (0..<9).map { Seat(index: $0) }
        for (i, raw) in arr.enumerated() where i < 9 {
            var sid: String? = nil
            var obj: [String: Any]? = nil
            if let s = raw as? String {
                sid = s
            } else if let d = raw as? [String: Any] {
                obj = d
                sid = d["id"] as? String
            }
            guard let id = sid, !id.isEmpty else { continue }  // null / 空位
            let p = peers[id]
            // 自己这一格永远用本地最新头像/昵称；服务端下发的旧 avatar（默认动物图）
            // 会在跳麦/心跳时被优先采用，造成"先动物头像再变真人头像"的闪烁。
            let isSelf = (id == selfId)
            let resolvedAvatar = isSelf
                ? (me.avatar.isEmpty ? (obj?["avatar"] as? String ?? p?.avatar ?? "") : me.avatar)
                : (obj?["avatar"] as? String ?? p?.avatar ?? "")
            let resolvedName = isSelf
                ? (me.nickname.isEmpty ? (obj?["name"] as? String ?? p?.name ?? "") : me.nickname)
                : (obj?["name"] as? String ?? p?.name ?? "")
            newSeats[i] = Seat(index: i,
                               id: id,
                               name: resolvedName,
                               avatar: resolvedAvatar,
                               role: obj?["role"] as? String ?? p?.role ?? "member",
                               mic: obj?["mic"] as? Bool ?? p?.mic ?? false,
                               level: newSeats[i].level)
        }
        seats = newSeats
    }

    private func formatDiagnose(_ o: [String: Any]) -> String {
        var s = ""
        s += "登录:\(o["joined"] as? Bool ?? false)  在麦:\(o["onSeat"] as? Bool ?? false)  开麦:\(o["micOn"] as? Bool ?? false)  回声消除:\(echoCancellation ? "开" : "关(无损)")\n"
        s += "音频上下文:\(o["audioCtx"] as? String ?? "-")  自电平:\((o["selfLevel"] as? NSNumber)?.intValue ?? -1)  音量:\((o["volume"] as? NSNumber)?.intValue ?? -1)\n"
        if let relay = o["relay"] as? [String: Any] {
            let rate = (relay["inRate"] as? NSNumber)?.doubleValue ?? 0
            s += "中转: sending=\(relay["sending"] as? Bool ?? false) receivers=\((relay["receivers"] as? NSNumber)?.intValue ?? 0) seq=\((relay["seq"] as? NSNumber)?.intValue ?? 0)\n"
            s += "播放引擎:\(relay["engine"] as? Bool ?? false) 采集引擎:\(relay["capEngine"] as? Bool ?? false) 输入采样率:\(Int(rate)) 声道:\((relay["inChannels"] as? NSNumber)?.intValue ?? 0)\n"
            s += "发送帧:\((relay["sentFrames"] as? NSNumber)?.intValue ?? 0) 非零样本:\((relay["sentNonZero"] as? NSNumber)?.intValue ?? 0) 队列:\((relay["queue"] as? NSNumber)?.intValue ?? 0) 定时器:\(relay["timer"] as? Bool ?? false)\n"
        }
        if let ps = o["peers"] as? [[String: Any]] {
            s += "对端(\(ps.count)):\n"
            for p in ps {
                let id = (p["id"] as? String ?? "").prefix(8)
                s += "  \(id) conn=\(p["conn"] as? String ?? "-") route=\(p["route"] as? String ?? "-") level=\((p["levels"] as? NSNumber)?.intValue ?? -1)\n"
            }
        }
        return s
    }

    // MARK: - 操作
    func login(_ u: String, _ p: String) { engine.call("login(\(Self.js(u)),\(Self.js(p)))") }
    func register(_ u: String, _ p: String, _ n: String) { engine.call("register(\(Self.js(u)),\(Self.js(p)),\(Self.js(n)))") }
    func logout() { engine.call("logout()") }
    func refreshRooms() { engine.call("listRooms()") }

    /// "进入我的房间 / 加入某房间"统一入口。
    /// 若引擎当前仍连着同一个房间（例如已缩小到悬浮球、或从房间 tab 切走），
    /// 直接切回房间页，不重复发 join——重复 join 会让服务端把同一 id 当作新人，
    /// 导致状态错乱而"进不去房间"。
    func checkAndJoin(_ room: String) {
        if screen == .room && !room.isEmpty && roomCode == room {
            restoreFromFloatBall()
            return
        }
        engine.call("checkRoom(\(Self.js(room)))")
    }

    func doJoin(_ room: String) {
        roomCode = room
        // 关键：进房前先激活 AVAudioSession 为 playAndRecord，
        // 否则引擎 join() 里的 getUserMedia 拿到的采集轨在 iOS 上是静音的。
        engine.activateAudioSession()
        engine.call("join(\(Self.js(room)))")
    }

    /// 真正离开房间（退出到登录/大厅并断开连接）。
    func leaveRoomToLobby() {
        engine.call("leave()")
        engine.deactivateAudioSession()
        toLobby()
        chats = []
        latencyMs = -1
    }

    /// 切回大厅 tab 的统一点：清悬浮球、选中大厅页。
    private func toLobby() {
        screen = .lobby
        selectedTab = 0
        showFloatBall = false
    }

    /// 缩小到悬浮球：房间连接、麦位、音频全部保持，只把房间页收起。
    func minimizeToFloatBall() {
        guard screen == .room else { return }
        showFloatBall = true
        selectedTab = 0
    }

    /// 点击悬浮球回到房间页（不重新 join）。
    func restoreFromFloatBall() {
        guard !roomCode.isEmpty else {
            showFloatBall = false
            selectedTab = 0
            return
        }
        showFloatBall = false
        screen = .room
        selectedTab = 1
    }

    /// 从悬浮球彻底退出房间。
    func exitRoomFromFloatBall() {
        showFloatBall = false
        leaveRoomToLobby()
    }

    func takeSeat(_ i: Int) { engine.call("takeSeat(\(i))") }
    func leaveSeat() { engine.call("leaveSeat()") }
    func toggleMic() { micOn.toggle(); engine.call("setMic(\(micOn))") }
    func toggleDeafen() { deafen.toggle(); engine.call("setDeafen(\(deafen))") }
    func toggleEar() { engine.call("setEarMonitor(\(!earMonitor))") }
    func toggleEchoCancellation() { engine.call("setEchoCancellation(\(!echoCancellation))") }
    func sendChat(_ t: String) { if !t.isEmpty { engine.call("chat(\(Self.js(t)))") } }
    func publish(_ on: Bool, _ name: String) { engine.call("publishRoom(\(on),\(Self.js(name)))") }
    func setNotice(_ t: String) { engine.call("setNotice(\(Self.js(t)))") }
    func updateProfile(_ n: String, _ avatar: String) { engine.call("updateProfile(\(Self.js(n)),\(Self.js(avatar)))") }
    func uploadAvatar(_ dataUrl: String) { engine.call("uploadAvatar(\(Self.js(dataUrl)))") }
    func uploadRoomBg(_ dataUrl: String) { engine.call("uploadRoomBg(\(Self.js(dataUrl)),\(Self.js(roomCode)))") }
    func kick(_ id: String) { engine.call("kick(\(Self.js(id)))") }
    func mute(_ id: String, on: Bool) { engine.call("setMute(\(Self.js(id)),\(on))") }
    func ban(_ id: String, on: Bool) { engine.call("setBan(\(Self.js(id)),\(on))") }
    func removeSeat(_ id: String) { engine.call("removeSeat(\(Self.js(id)))") }
    func assignSeat(_ id: String, _ i: Int) { engine.call("assignSeat(\(Self.js(id)),\(i))") }
    func setRole(_ id: String, role: String) { engine.call("setRole(\(Self.js(id)),\(Self.js(role)))") }
    func diagnose() { engine.call("diagnose()") }

    func showMsg(_ m: String) {
        guard !m.isEmpty else { return }
        toast = m
        showToast = true
        toastWork?.cancel()
        toastWork = DispatchWorkItem { self.showToast = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: toastWork!)
    }
}
