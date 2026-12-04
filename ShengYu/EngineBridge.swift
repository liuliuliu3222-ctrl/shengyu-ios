import Foundation
import AVFoundation
import SwiftUI

/// 原生语音引擎（无 WebView / 无网页）。
/// 直接用 URLSession 走 HTTP API + WebSocket 信令，用 AVAudioEngine 做 48kHz PCM16 采集/播放。
/// 对外接口与旧 JS 引擎一致：call("VoiceEngine.xxx(...)") 调用 + onEvent(event, json) 回传，
/// 因此 AppState 与所有 SwiftUI 界面无需改动。
final class EngineBridge: NSObject, ObservableObject {

    static let shared = EngineBridge()

    /// 事件回调（主线程）：(event, JSON 字符串)，事件名与 JSON 结构与 engine.js 完全一致
    var onEvent: ((String, String) -> Void)?
    @Published var engineReady = false

    // MARK: - 可配置服务器 / 访问码（持久化）
    @Published var serverUrl: String = UserDefaults.standard.string(forKey: "sy_server") ?? "https://a6f70ad8f98563b54.app.workbuddy.host" {
        didSet { UserDefaults.standard.set(serverUrl, forKey: "sy_server") }
    }
    @Published var shareCode: String = UserDefaults.standard.string(forKey: "sy_code") ?? "RPJ2CPK2HK" {
        didSet { UserDefaults.standard.set(shareCode, forKey: "sy_code") }
    }

    // MARK: - 引擎内部状态
    private var token: String = UserDefaults.standard.string(forKey: "sy_token") ?? ""
    private var user: [String: Any] = [:]
    private var selfId: String = ""
    private var room: String = ""
    private var roomName: String = ""
    private var notice: String = ""
    private var myRole: String = "member"
    private var joined = false
    private var manualLeave = false

    private var micOn = true
    private var forceMuted = false
    private var onSeat = false
    private var deafen = false
    private var volume: Int = 100
    private var seats: [Any?] = Array(repeating: nil, count: 9)
    private var peers: [String: [String: Any]] = [:]     // id -> peer 信息
    private var relaySeq: Int = 0
    private var lastAudioSend: TimeInterval = 0

    // MARK: - 网络
    private var ws: URLSessionWebSocketTask?
    private var connectTimer: Timer?
    private var connectDone: ((Bool) -> Void)?
    private var reconnectTimer: Timer?
    private let httpSession = URLSession(configuration: .default)

    // MARK: - 音频
    // 【决定性重构】采集与播放彻底分离为两个独立的 AVAudioEngine。
    // 旧架构共用引擎：上麦时 startMicCapture 里 audioEngine.stop() 会掐断正在播放的
    // 对方音频（playerNode 停播、缓冲丢失），这就是"自己麦动却听不到对方"的根因。
    // 分离后：采集引擎随上下麦启停（满足"下麦不调用麦克风"），播放引擎常驻，永不互相打断。
    private let captureEngine = AVAudioEngine()   // 只做麦克风采集
    private let playEngine = AVAudioEngine()       // 只做远端音频播放
    private var playerNodes: [String: AVAudioPlayerNode] = [:]
    private var inputFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var micTapInstalled = false
    // 【AEC 修复】回声消除开启时，麦克风 tap 必须装在"播放引擎"的 inputNode 上：
    // 系统 VPIO 的回声参考取自同一引擎的输出总线（即正在播放的对端声音）。
    // 若采集/播放分属两个引擎，VPIO 拿不到参考 → AEC 形同虚设（这正是"回声消除没用"的根因）。
    private var micTapOnPlayEngine = false
    // 系统语音处理(VPIO)是否已启用：AEC 开=开 VP，关=关 VP（保持无损）。
    private var voiceProcessingEnabled = false
    private var audioSessionConfigured = false
    private var outputConnected = false
    private var meterTimer: Timer?
    private var rttTimer: Timer?
    private var rttSentAt: TimeInterval = 0
    private var selfLevel: Int = 0
    private var peerLevels: [String: Int] = [:]
    private var sentNonZero: Int = 0      // 最近一帧发送中非零样本数（诊断用）
    private var sentFrames: Int = 0       // 已发送帧数（诊断用）
    private let levelLock = NSLock()

    // 音频分帧发送队列：一次 tap 回调切成多帧后逐帧发出。
    // 【卡顿根因修复】旧代码用固定 6ms 间隔发送：一次 tap(~4741样本≈99ms音频)切成5帧，
    // 6ms×5=30ms 就把 99ms 的音频全部挤出去，剩下 70ms 空档——接收端听到"突发+静音"
    // 的断续，即咔咔/电流声。且 6ms 只比服务端 5ms 限速多 1ms，定时器抖动就会丢帧。
    // 新策略：每帧带上它代表的真实音频时长(样本数/采样率≈21ms)，按该时长调度下一帧，
    // 使发送速度 == 说话速度，队列稳定、不丢帧、接收端播放连续。
    private var audioSendQueue: [[String: Any]] = []
    private var audioSendActive = false    // 是否处于发送会话（房间内开麦）
    private var audioSendPumping = false   // 自调度循环是否在运行（有 pending 的 asyncAfter）
    private let audioSendLock = NSLock()
    private let audioSendQueueQueue = DispatchQueue(label: "sy.audio.send.queue")

    private class RelayRecv {
        var queue: [[Float]] = []
        var qpos = 0                       // 当前 chunk 已消费位置
        var buffered = 0
        var started = false
        // 消费端驱动的平滑欠流（对齐 Web 端 engine.js 的 lastSample/fade）
        var lastSample: Float = 0          // 最后输出的采样值，欠流时用它淡出
        var fade: Float = 1                // 淡出系数，1=满，欠流时递减
        // 消费端驱动的精确排程游标：下一个 buffer 要排到的绝对 sampleTime（节点时间轴）。
        // 用节点自身播放时钟算差额，首尾相接排程——播放速率完全由音频硬件锁定，
        // 不依赖 completionHandler（其回调时机不精确，是偶发欠流电音的根因）。
        var nextScheduleTime: AVAudioFramePosition = 0
    }
    private var relayRecv: [String: RelayRecv] = [:]
    private let recvLock = NSLock()

    // 消费端驱动的播放泵：固定周期从抖动缓冲取数据、精确排入 playerNode。
    // 播放节奏由音频硬件时钟锁定，与网络到达时刻无关 → 无空档、无硬跳、无电音。
    private var playbackPump: DispatchSourceTimer?
    private var playbackPumpActive = false
    private let playbackPumpQueue = DispatchQueue(label: "sy.audio.playback.pump")

    private let sampleRate: Double = 48000
    private let relayRate: Double = 48000

    /// 回声消除(AEC)开关：默认关闭以保持无损音质（.default 模式不做任何系统 DSP）。
    /// 开启后音频会话切到 .voiceChat，由系统做回声消除——但系统 voiceChat 链会连带
    /// 增益控制/噪声抑制，音质会有轻微处理。可在设置里随时切换。
    private var echoCancellation: Bool = UserDefaults.standard.bool(forKey: "sy_aec") {
        didSet { UserDefaults.standard.set(echoCancellation, forKey: "sy_aec") }
    }

    override init() {
        super.init()
        // 【启动闪退修复】App 启动最早期绝不能碰音频：此刻音频会话尚未就绪、
        // 麦克风权限可能还是 notDetermined，configureAudioSession() 里的
        // setCategory(.playAndRecord)+setActive(true) 再叠加 audioEngine.start()
        // 会抛 Objective-C 异常，try? 吞不掉 → 打开即闪退。
        // 音频会话与音频引擎全部延迟到"进房 / 上麦 / 播放"时按需初始化。
        DispatchQueue.main.async { self.engineReady = true }
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] note in
            guard let self = self,
                  let info = note.userInfo,
                  let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .ended { self.reactivateAudio() }
        }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.reactivateAudio() }
    }

    /// AVAudioEngine / AVAudioSession 的方法在引擎状态异常（被中断、权限未定、
    /// 路由切换、重复 attach 等）时会抛 Objective-C NSException，Swift 的 try? 无法捕获，
    /// 会导致 App 直接闪退（典型症状：别人进房开麦后我这边瞬间退出）。
    /// 用 ObjCExceptionCatch 的 @try/@catch 兜住，音频异常时静默降级而绝不崩溃。
    private func guardedAudio(_ block: () -> Void) {
        _ = ObjCExceptionCatch.runSafe(block)
    }

    // MARK: - 事件回传（与 engine.js bridge 一致，始终主线程）
    private func emit(_ event: String, _ obj: [String: Any] = [:]) {
        var json = "{}"
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
           let s = String(data: data, encoding: .utf8) { json = s }
        DispatchQueue.main.async { self.onEvent?(event, json) }
    }

    // MARK: - JS 调用兼容层：解析 "VoiceEngine.xxx(args...)" 路由到原生方法
    func call(_ js: String) {
        let expr = js.hasPrefix("VoiceEngine.") ? String(js.dropFirst("VoiceEngine.".count)) : js
        guard let lp = expr.firstIndex(of: "("), expr.hasSuffix(")") else { return }
        let name = String(expr[..<lp])
        let inner = expr[expr.index(after: lp)..<expr.endIndex]
        let argText = String(inner.dropLast())
        dispatch(method: name, args: Self.parseArgs(argText))
    }

    /// 解析 JS 调用参数：字符串(带引号，含转义)、数字、true/false
    private static func parseArgs(_ text: String) -> [Any] {
        let s = Array(text)
        var out: [Any] = []
        var i = 0
        func skipSpace() { while i < s.count && (s[i] == " " || s[i] == "\t") { i += 1 } }
        while i < s.count {
            skipSpace()
            if i >= s.count { break }
            let c = s[i]
            if c == "\"" {
                i += 1
                var str = ""
                while i < s.count {
                    let ch = s[i]
                    if ch == "\\" && i + 1 < s.count {
                        let n = s[i + 1]
                        if n == "n" { str.append("\n") }
                        else if n == "r" { str.append("\r") }
                        else if n == "t" { str.append("\t") }
                        else { str.append(n) }
                        i += 2
                        continue
                    }
                    if ch == "\"" { i += 1; break }
                    str.append(ch); i += 1
                }
                out.append(str)
            } else if c == "t" {
                out.append(true); i += 4
            } else if c == "f" {
                out.append(false); i += 5
            } else {
                var num = ""
                while i < s.count && (s[i].isNumber || s[i] == "-" || s[i] == ".") {
                    num.append(s[i]); i += 1
                }
                if let d = Double(num) { out.append(d) }
                else { while i < s.count && s[i] != "," { i += 1 } }
            }
            skipSpace()
            if i < s.count && s[i] == "," { i += 1 }
        }
        return out
    }

    static func jsStr(_ s: String) -> String {
        let escaped = s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
        return "\"\(escaped)\""
    }

    private func dispatch(method: String, args: [Any]) {
        func str(_ i: Int) -> String {
            if args.count <= i { return "" }
            if let d = args[i] as? Double, d == d.rounded() && d < 1e12 { return String(Int(d)) }
            return "\(args[i])"
        }
        func num(_ i: Int) -> Int {
            if args.count <= i { return 0 }
            if let d = args[i] as? Double { return Int(d) }
            if let n = args[i] as? Int { return n }
            return 0
        }
        func bool(_ i: Int) -> Bool {
            if args.count <= i { return false }
            if let b = args[i] as? Bool { return b }
            return (args[i] as? Double ?? 0) != 0
        }
        switch method {
        case "restore": restore(token: str(0))
        case "login": login(str(0), str(1))
        case "register": register(str(0), str(1), str(2))
        case "me": me()
        case "logout": logout()
        case "updateProfile": updateProfile(str(0), str(1))
        case "checkRoom": checkRoom(str(0))
        case "listRooms": listRooms()
        case "join": joinRoom(str(0))
        case "leave": leaveRoom()
        case "setMic": setMic(bool(0))
        case "setDeafen": setDeafen(bool(0))
        case "setVolume": setVolume(num(0))
        case "setEarMonitor": setEarMonitor(bool(0))
        case "resumeAudio": reactivateAudio()
        case "setNotice": setNotice(str(0))
        case "getNotice": getNotice(str(0))
        case "getRoomBg": getRoomBg(str(0))
        case "uploadAvatar": uploadAvatar(str(0))
        case "uploadRoomBg": uploadRoomBg(str(0), str(1))
        case "chat": chat(str(0))
        case "takeSeat": takeSeat(num(0))
        case "leaveSeat": leaveSeat()
        case "assignSeat": assignSeat(str(0), num(1))
        case "removeSeat": removeSeat(str(0))
        case "kick": kick(str(0))
        case "setMute": setMute(str(0), bool(1))
        case "setBan": setBan(str(0), bool(1))
        case "setRole": setRole(str(0), str(1))
        case "transfer": transfer(str(0))
        case "publishRoom": publishRoom(bool(0), str(1))
        case "setEchoCancellation": setEchoCancellation(bool(0))
        case "getEchoCancellation": emit("onEchoCancellation", ["on": echoCancellation])
        case "ping": ping()
        case "diagnose": diagnose()
        default: break
        }
    }

    // MARK: - HTTP API
    private func apiURL(_ path: String, query: [String: String] = [:]) -> URL? {
        var base = serverUrl
        while base.hasSuffix("/") { base.removeLast() }
        guard var comps = URLComponents(string: base + path) else { return nil }
        var items = comps.queryItems ?? []
        if !shareCode.isEmpty { items.append(URLQueryItem(name: "sharecode", value: shareCode)) }
        for (k, v) in query { items.append(URLQueryItem(name: k, value: v)) }
        if !token.isEmpty { items.append(URLQueryItem(name: "token", value: token)) }
        comps.queryItems = items
        return comps.url
    }

    private func api(_ path: String, method: String = "GET", body: [String: Any]? = nil,
                     query: [String: String] = [:], completion: @escaping (Result<[String: Any], Error>) -> Void) {
        guard let url = apiURL(path, query: query) else {
            completion(.failure(NSError(domain: "url", code: -1))); return
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !token.isEmpty { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let b = body, let data = try? JSONSerialization.data(withJSONObject: b, options: []) {
            req.httpBody = data
        }
        httpSession.dataTask(with: req) { data, resp, err in
            if let err = err { completion(.failure(err)); return }
            guard let data = data else { completion(.failure(NSError(domain: "data", code: -1))); return }
            var obj: [String: Any] = [:]
            if let j = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] { obj = j }
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if status >= 200 && status < 300 { completion(.success(obj)) }
            else {
                let msg = obj["error"] as? String ?? "请求失败"
                completion(.failure(NSError(domain: "api", code: status, userInfo: [NSLocalizedDescriptionKey: msg])))
            }
        }.resume()
    }

    private func restore(token: String) {
        self.token = token
        UserDefaults.standard.set(token, forKey: "sy_token")
        emit("onRestored", ["hasToken": !token.isEmpty])
    }

    private func login(_ u: String, _ p: String) {
        api("/api/login", method: "POST", body: ["username": u, "password": p]) { [weak self] r in
            guard let self = self else { return }
            switch r {
            case .success(let o):
                guard let t = o["token"] as? String, let usr = o["user"] as? [String: Any] else {
                    self.emit("onAuth", ["ok": false, "error": "返回数据异常"]); return
                }
                self.token = t; self.user = usr
                UserDefaults.standard.set(t, forKey: "sy_token")
                self.emit("onAuth", ["ok": true, "token": t, "user": usr])
            case .failure(let e):
                self.emit("onAuth", ["ok": false, "error": e.localizedDescription])
            }
        }
    }

    private func register(_ u: String, _ p: String, _ n: String) {
        api("/api/register", method: "POST", body: ["username": u, "password": p, "nickname": n]) { [weak self] r in
            guard let self = self else { return }
            switch r {
            case .success(let o):
                guard let t = o["token"] as? String, let usr = o["user"] as? [String: Any] else {
                    self.emit("onAuth", ["ok": false, "error": "返回数据异常"]); return
                }
                self.token = t; self.user = usr
                UserDefaults.standard.set(t, forKey: "sy_token")
                self.emit("onAuth", ["ok": true, "token": t, "user": usr])
            case .failure(let e):
                self.emit("onAuth", ["ok": false, "error": e.localizedDescription])
            }
        }
    }

    private func me() {
        api("/api/me") { [weak self] r in
            guard let self = self else { return }
            switch r {
            case .success(let o):
                if let usr = o["user"] as? [String: Any] { self.user = usr }
                self.emit("onMe", ["ok": true, "user": self.user])
            case .failure(let e):
                self.emit("onMe", ["ok": false, "error": e.localizedDescription])
            }
        }
    }

    private func logout() {
        token = ""; user = [:]
        UserDefaults.standard.removeObject(forKey: "sy_token")
        emit("onLoggedOut")
    }

    private func updateProfile(_ nickname: String, _ avatar: String) {
        api("/api/profile", method: "POST", body: ["nickname": nickname, "avatar": avatar]) { [weak self] r in
            guard let self = self else { return }
            switch r {
            case .success(let o):
                if let usr = o["user"] as? [String: Any] { self.user = usr }
                self.emit("onProfile", ["ok": true, "user": self.user])
            case .failure(let e):
                self.emit("onProfile", ["ok": false, "error": e.localizedDescription])
            }
        }
    }

    private func checkRoom(_ r: String) {
        api("/api/room-exists", query: ["room": r]) { [weak self] res in
            guard let self = self else { return }
            switch res {
            case .success(let o): self.emit("onRoomCheck", ["room": r, "exists": o["exists"] as? Bool ?? false])
            case .failure(let e): self.emit("onRoomCheck", ["room": r, "exists": false, "error": e.localizedDescription])
            }
        }
    }

    private func listRooms() {
        api("/api/rooms") { [weak self] r in
            guard let self = self else { return }
            switch r {
            case .success(let o): self.emit("onRooms", ["ok": true, "rooms": o["rooms"] ?? []])
            case .failure(let e): self.emit("onRooms", ["ok": false, "error": e.localizedDescription, "rooms": []])
            }
        }
    }

    private func getNotice(_ r: String) {
        api("/api/room-notice", query: ["room": r]) { [weak self] res in
            guard let self = self else { return }
            var t = ""
            if case .success(let o) = res { t = o["text"] as? String ?? "" }
            self.emit("onNotice", ["text": t])
        }
    }

    private func getRoomBg(_ r: String) {
        api("/api/room-bg", query: ["room": r]) { [weak self] res in
            guard let self = self else { return }
            var u = ""
            if case .success(let o) = res { u = o["url"] as? String ?? "" }
            self.emit("onRoomBg", ["url": u])
        }
    }

    private func setNotice(_ text: String) {
        let t = String(text.prefix(60))
        notice = t
        sendWS(["type": "set-notice", "text": t])
        emit("onNotice", ["text": t])
    }

    private func uploadAvatar(_ dataUrl: String) {
        api("/api/avatar", method: "POST", body: ["data": dataUrl]) { [weak self] r in
            guard let self = self else { return }
            switch r {
            case .success(let o):
                if let usr = o["user"] as? [String: Any] { self.user = usr }
                self.emit("onAvatar", ["ok": true, "url": o["url"] ?? "", "user": self.user])
            case .failure(let e):
                self.emit("onAvatar", ["ok": false, "error": e.localizedDescription])
            }
        }
    }

    private func uploadRoomBg(_ dataUrl: String, _ r: String) {
        api("/api/room-bg", method: "POST", body: ["data": dataUrl, "room": r]) { [weak self] res in
            guard let self = self else { return }
            switch res {
            case .success(let o): self.emit("onRoomBgUploaded", ["ok": true, "url": o["url"] ?? ""])
            case .failure(let e): self.emit("onRoomBgUploaded", ["ok": false, "error": e.localizedDescription])
            }
        }
    }

    // MARK: - WebSocket
    private func wsURL() -> URL? {
        var base = serverUrl
        while base.hasSuffix("/") { base.removeLast() }
        guard var comps = URLComponents(string: base) else { return nil }
        comps.scheme = (comps.scheme == "https") ? "wss" : "ws"
        var items = comps.queryItems ?? []
        if !shareCode.isEmpty { items.append(URLQueryItem(name: "sharecode", value: shareCode)) }
        comps.queryItems = items
        return comps.url
    }

    func connectWS(completion: @escaping (Bool) -> Void) {
        guard let url = wsURL() else { completion(false); return }
        let task = httpSession.webSocketTask(with: url)
        ws = task
        connectDone = completion
        task.resume()
        // 用一次 ping 探测握手是否成功（服务端 ping 不要求已进房）
        connectTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
            guard let self = self, let done = self.connectDone else { return }
            self.connectDone = nil
            task.cancel()
            done(false)
        }
        // 稍等握手完成后再发探测 ping（URLSessionWebSocketTask 无 onOpen 回调）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.sendWS(["type": "ping", "t": Date().timeIntervalSince1970 * 1000])
        }
        receiveLoop()
    }

    private func receiveLoop() {
        ws?.receive { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let message):
                let text: String?
                switch message {
                case .string(let t): text = t
                case .data(let d): text = String(data: d, encoding: .utf8)
                @unknown default: text = nil
                }
                DispatchQueue.main.async {
                    if let text = text { self.handleWSMessage(text) }
                    self.receiveLoop()
                }
            case .failure:
                DispatchQueue.main.async {
                    if !self.manualLeave && self.joined {
                        self.emit("onConnState", ["ws": false, "peers": 0, "disconnected": true])
                        self.scheduleReconnect()
                    }
                }
            }
        }
    }

    private func scheduleReconnect() {
        reconnectTimer?.invalidate()
        reconnectTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
            guard let self = self, !self.manualLeave, self.joined else { return }
            self.connectWS { ok in if ok { self.doJoin() } }
        }
    }

    private func sendWS(_ obj: [String: Any]) {
        guard let ws = ws else { return }
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let text = String(data: data, encoding: .utf8) else { return }
        ws.send(.string(text)) { _ in }
    }

    // MARK: - WS 消息处理（对齐 engine.js 的 switch）
    private func handleWSMessage(_ text: String) {
        guard let data = text.data(using: .utf8),
              let msg = (try? JSONSerialization.jsonObject(with: data, options: [])) as? [String: Any],
              let type = msg["type"] as? String else { return }
        switch type {
        case "pong":
            // 连接探测：首个 pong 视为握手成功
            if let done = connectDone {
                connectDone = nil
                connectTimer?.invalidate()
                done(true)
            } else if rttSentAt > 0, msg["t"] != nil {
                let ms = max(0, Int((Date().timeIntervalSince1970 - rttSentAt) * 1000))
                rttSentAt = 0
                emit("onRtt", ["ms": ms])
            }
        case "joined":
            selfId = msg["selfId"] as? String ?? ""
            room = msg["room"] as? String ?? room
            myRole = msg["role"] as? String ?? "member"
            roomName = msg["roomName"] as? String ?? ""
            joined = true
            if let arr = msg["seats"] as? [Any] { seats = normalizeSeats(arr) }
            for p in (msg["members"] as? [[String: Any]]) ?? [] {
                if let id = p["id"] as? String, id != selfId { peers[id] = p }
            }
            refreshSeatState()
            sendWS(["type": "mic", "on": micOn])
            if let n = msg["notice"] as? String { notice = n; emit("onNotice", ["text": n]) }
            emit("onJoined", [
                "room": room, "role": myRole, "selfId": selfId,
                "members": membersList(), "seats": seatsPayload(),
                "published": msg["published"] as? Bool ?? false,
                "roomName": roomName, "notice": notice,
            ])
            startRTT()
            emit("onConnState", ["ws": true])
        case "seat-state":
            if let arr = msg["seats"] as? [Any] {
                seats = normalizeSeats(arr)
                refreshSeatState()
                emit("onSeatState", ["seats": seatsPayload()])
            }
        case "seat-changed":
            emit("onSeatChanged", ["by": msg["by"] ?? "", "index": msg["index"] ?? -1, "kicked": msg["kicked"] as? Bool ?? false])
        case "peer-joined":
            if let p = msg["peer"] as? [String: Any], let id = p["id"] as? String {
                peers[id] = p
                emit("onPeerJoined", ["peer": p])
                emit("onToast", ["msg": "\(p["name"] as? String ?? "有人") 加入了房间"])
            }
        case "peer-left":
            if let id = msg["id"] as? String {
                peers.removeValue(forKey: id)
                recvLock.lock(); relayRecv.removeValue(forKey: id); recvLock.unlock()
                removePlayer(for: id)
                emit("onPeerLeft", ["id": id])
            }
        case "notice-update":
            notice = String((msg["text"] as? String ?? "").prefix(60))
            emit("onNotice", ["text": notice, "by": msg["by"] ?? ""])
        case "notice-denied":
            emit("onToast", ["msg": "只有房主可以修改公告"])
        case "room-state":
            if let rn = msg["roomName"] as? String { roomName = rn }
            if let n = msg["notice"] as? String { notice = n; emit("onNotice", ["text": n]) }
            for m in (msg["members"] as? [[String: Any]]) ?? [] {
                if let id = m["id"] as? String {
                    if id == selfId { myRole = m["role"] as? String ?? myRole }
                    else { peers[id] = m }
                }
            }
            if let arr = msg["seats"] as? [Any] {
                seats = normalizeSeats(arr)
                refreshSeatState()
                emit("onSeatState", ["seats": seatsPayload()])
            }
            emit("onRoomState", ["members": membersList(), "myRole": myRole, "roomName": roomName])
        case "publish-state":
            if let rn = msg["roomName"] as? String { roomName = rn }
            emit("onPublish", ["on": msg["on"] as? Bool ?? false, "roomName": roomName])
        case "mic-update":
            if let id = msg["id"] as? String {
                let on = msg["on"] as? Bool ?? false
                if var p = peers[id] { p["mic"] = on; peers[id] = p }
                if id == selfId { micOn = on; applyMicCapture() }
                emit("onMicUpdate", ["id": id, "on": on])
            }
        case "chat":
            emit("onChat", [
                "from": msg["from"] ?? "", "name": msg["name"] ?? "", "text": msg["text"] ?? "",
                "time": msg["time"] ?? 0, "system": msg["system"] as? Bool ?? false,
                "self": (msg["from"] as? String) == selfId,
            ])
        case "audio":
            if let data = msg["data"] as? String, let from = msg["from"] as? String, from != selfId {
                pushRelayAudio(from: from, data: data)
            }
        case "kicked":
            manualLeave = true
            emit("onKicked", ["by": msg["by"] ?? ""])
            resetRoom()
        case "force-muted":
            // 服务端 on=true 表示"解除禁麦"，on=false 表示"禁麦"
            let enabled = msg["on"] as? Bool ?? false
            let reason = msg["reason"] as? String ?? ""
            micOn = enabled
            forceMuted = !enabled
            applyMicCapture()
            // AppState 的 onForceMuted 把 o["on"] 读成 forceMuted（锁状态），这里对齐：
            // on = 是否处于禁麦锁定 = !enabled
            emit("onForceMuted", ["on": !enabled, "locked": forceMuted, "micOn": enabled, "by": msg["by"] ?? "", "reason": reason])
        case "chat-banned":
            emit("onChatBanned", ["on": msg["on"] as? Bool ?? false, "by": msg["by"] ?? "房主", "reason": msg["reason"] ?? ""])
        case "you-are-owner":
            myRole = "owner"
            emit("onYouAreOwner")
            emit("onRoomState", ["members": membersList(), "myRole": myRole, "roomName": roomName])
        case "auth-failed":
            emit("onAuthFailed", ["msg": msg["message"] ?? "登录已失效"])
        case "join-denied":
            emit("onJoinDenied", ["reason": msg["reason"] ?? "", "msg": msg["message"] ?? "无法进入房间"])
        case "role-revoked":
            myRole = "member"
            emit("onYouAreMember")
            emit("onRoomState", ["members": membersList(), "myRole": myRole, "roomName": roomName])
        default: break
        }
    }

    private func normalizeSeats(_ arr: [Any]) -> [Any?] {
        var out: [Any?] = Array(repeating: nil, count: 9)
        for (i, v) in arr.enumerated() where i < 9 {
            if let s = v as? String { out[i] = s }
            else if let n = v as? NSNumber, n.intValue >= 0 { out[i] = n.stringValue }
        }
        return out
    }

    /// seats -> 可 JSON 序列化数组（nil 转 NSNull），与服务端下发的 [String?] 结构一致
    private func seatsPayload() -> [Any] {
        seats.map { (s: Any?) -> Any in s as? String ?? NSNull() }
    }

    private func membersList() -> [[String: Any]] {
        peers.values.map { p in
            [
                "id": p["id"] ?? "", "name": p["name"] ?? "", "avatar": p["avatar"] ?? "",
                "mic": p["mic"] ?? false, "role": p["role"] ?? "member",
                "userId": p["userId"] ?? "", "chatBanned": p["chatBanned"] ?? false,
            ]
        }
    }

    // MARK: - 房间操作
    /// 进房前先确认麦克风授权状态。权限为 .undetermined 时 inputNode.inputFormat
    /// 的采样率可能为 0，导致采集 tap 装不上 → 表现就是"对面听不到我说话、我麦圈不动"。
    /// 已授权/已拒绝都直接继续进房；只有首次才弹系统授权框。
    private func requestMicPermission(_ completion: @escaping () -> Void) {
        switch AVAudioSession.sharedInstance().recordPermission {
        case .granted, .denied:
            completion()
        case .undetermined:
            AVAudioSession.sharedInstance().requestRecordPermission { _ in
                DispatchQueue.main.async { completion() }
            }
        @unknown default:
            completion()
        }
    }

    private func joinRoom(_ r: String) {
        manualLeave = false
        room = r
        if selfId.isEmpty {
            selfId = UserDefaults.standard.string(forKey: "sy_peerid") ?? {
                let id = UUID().uuidString
                UserDefaults.standard.set(id, forKey: "sy_peerid")
                return id
            }()
        }
        requestMicPermission { [weak self] in
            guard let self = self else { return }
            self.connectWS { ok in
                if ok { self.doJoin() }
                else { self.emit("onJoinError", ["error": "连接服务器失败，请检查网络或访问码"]) }
            }
        }
    }

    private func doJoin() {
        sendWS([
            "type": "join", "room": room,
            "name": (user["nickname"] as? String) ?? "我",
            "id": selfId, "token": token,
        ])
    }

    private func leaveRoom() {
        manualLeave = true
        if joined { sendWS(["type": "leave"]) }
        resetRoom()
        emit("onLeft")
    }

    private func resetRoom() {
        reconnectTimer?.invalidate(); reconnectTimer = nil
        stopMeter(); stopRTT(); stopAudioSendTimer(); stopPlaybackPump()
        ws?.cancel(); ws = nil
        stopMicCapture()
        recvLock.lock(); relayRecv.removeAll(); recvLock.unlock()
        for id in Array(playerNodes.keys) { removePlayer(for: id) }
        peers.removeAll()
        seats = Array(repeating: nil, count: 9)
        joined = false; myRole = "member"; notice = ""
        onSeat = false; forceMuted = false; micOn = true
        emit("onConnState", ["ws": false])
    }

    private func refreshSeatState() {
        let was = onSeat
        var idx = -1
        for (i, s) in seats.enumerated() {
            if let id = s as? String, id == selfId { idx = i; break }
        }
        onSeat = idx >= 0
        if was != onSeat { emit("onMySeat", ["onSeat": onSeat, "index": idx]) }
        applyMicCapture()
    }

    private func setMic(_ on: Bool) {
        if on && forceMuted { emit("onToast", ["msg": "你已被禁麦，无法开麦"]); return }
        if on && !onSeat { emit("onToast", ["msg": "请先上麦再开麦"]); applyMicCapture(); return }
        micOn = on
        applyMicCapture()
        sendWS(["type": "mic", "on": micOn])
        emit("onMicState", ["on": micOn, "locked": forceMuted, "onSeat": onSeat, "sending": micOn && !forceMuted && onSeat])
    }

    private func setDeafen(_ on: Bool) { deafen = on; emit("onDeafen", ["on": on]) }
    private func setVolume(_ v: Int) { volume = max(0, min(100, v)); emit("onVolume", ["v": volume]) }
    private func setEarMonitor(_ on: Bool) { emit("onEarMonitor", ["on": on]) }

    private func chat(_ text: String) { sendWS(["type": "chat", "text": text]) }
    private func takeSeat(_ i: Int) { sendWS(["type": "take-seat", "index": i]) }
    private func leaveSeat() { sendWS(["type": "leave-seat"]) }
    private func assignSeat(_ id: String, _ i: Int) { sendWS(["type": "assign-seat", "targetId": id, "index": i]) }
    private func removeSeat(_ id: String) { sendWS(["type": "remove-seat", "targetId": id]) }
    private func kick(_ id: String) { sendWS(["type": "kick", "targetId": id]) }
    private func setMute(_ id: String, _ on: Bool) { sendWS(["type": "set-mute", "targetId": id, "on": on]) }
    private func setBan(_ id: String, _ on: Bool) { sendWS(["type": "set-ban", "targetId": id, "on": on]) }
    private func setRole(_ id: String, _ role: String) { sendWS(["type": "set-role", "targetId": id, "role": role]) }
    private func transfer(_ id: String) { sendWS(["type": "transfer", "targetId": id]) }
    private func publishRoom(_ on: Bool, _ name: String) { sendWS(["type": "publish", "on": on, "name": name]) }

    private func ping() {
        rttSentAt = Date().timeIntervalSince1970
        sendWS(["type": "ping", "t": Date().timeIntervalSince1970 * 1000])
    }
    private func startRTT() {
        stopRTT()
        rttTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in self?.ping() }
    }
    private func stopRTT() { rttTimer?.invalidate(); rttTimer = nil }

    // MARK: - 兼容旧调用点（AppState 保留这些方法调用，原生引擎内部已自行管理音频会话/麦克风）
    func activateAudioSession() { ensureAudioReady() }
    func deactivateAudioSession() { stopMicCapture() }
    func startAudioKeepAlive() { /* 原生引擎无需保活定时器 */ }
    func stopAudioKeepAlive() { }

    /// 幂等：确保音频会话处于 playAndRecord + active。
    /// 【重要】这里绝不能 start 引擎！进房时(onJoined)会走 activateAudioSession→这里，
    /// 若此时引擎无 input tap 就先启动，之后再装 tap 会拿不到麦克风数据(自电平恒为0)。
    /// 引擎只在 startMicCapture / ensurePlayer 里、且 tap/node 就绪后才启动。
    private func ensureAudioReady() {
        guardedAudio {
            let s = AVAudioSession.sharedInstance()
            // AEC 关：.default 模式——整条链路零系统 DSP，音质无损（默认）。
            // AEC 开：.voiceChat 模式——系统级回声消除（会连带轻微增益/降噪处理）。
            let wantMode: AVAudioSession.Mode = echoCancellation ? .voiceChat : .default
            if s.category != .playAndRecord || s.mode != wantMode {
                try? s.setCategory(.playAndRecord, mode: wantMode, options: [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP])
            }
            try? s.setPreferredSampleRate(sampleRate)
            try? s.setPreferredIOBufferDuration(0.01)
            // 无条件重激活：中断后必须重试，setActive(true) 本身幂等
            try? s.setActive(true, options: [.notifyOthersOnDeactivation])
            audioSessionConfigured = true

            // 【AEC 关键修复】真正启用系统回声消除：在播放引擎的 inputNode 上开 voice processing。
            // 只切 .voiceChat mode 而不调这个 API，系统不会做 AEC——这是之前"开关没用"的根因之一。
            // 【根因之二】VPIO 的回声参考取自引擎输出总线(mainMixer→outputNode)。必须先建好
            // 播放图再启用 VP，否则 AEC 初始化时 output bus 为空、没有参考可减 → 形同虚设。
            if echoCancellation && !voiceProcessingEnabled {
                if !outputConnected {
                    try? playEngine.connect(playEngine.mainMixerNode, to: playEngine.outputNode, format: nil)
                    outputConnected = true
                }
                if (try? playEngine.inputNode.setVoiceProcessingEnabled(true)) != nil {
                    voiceProcessingEnabled = true
                    // VP 开启后 inputNode 输出格式可能变化，采集必须重新读取格式重装 tap。
                    if micTapInstalled {
                        playEngine.inputNode.removeTap(onBus: 0)
                        micTapInstalled = false
                    }
                }
            } else if !echoCancellation && voiceProcessingEnabled {
                if (try? playEngine.inputNode.setVoiceProcessingEnabled(false)) != nil {
                    voiceProcessingEnabled = false
                    if micTapInstalled {
                        playEngine.inputNode.removeTap(onBus: 0)
                        micTapInstalled = false
                    }
                }
            }
        }
    }

    /// 切换回声消除。系统 VPIO 必须在引擎"未运行"时启用，且采集节点会随 VP 变化，
    /// 因此需要停播放引擎→重建 audio session/VP→重启引擎→重装采集，全链路重建才生效。
    func setEchoCancellation(_ on: Bool) {
        guard echoCancellation != on else { return }
        echoCancellation = on
        if joined {
            // 1) 停掉麦克风与播放引擎（VPIO 只能在 stop 状态切换）
            stopMicCapture()
            stopAudioSendTimer()
            guardedAudio {
                if playEngine.isRunning { playEngine.stop() }
                if captureEngine.isRunning { captureEngine.stop() }
            }
            // 2) 清空所有对端播放节点与排程游标——引擎重启后时间轴归零，必须重建
            guardedAudio {
                for node in playerNodes.values {
                    node.stop()
                    playEngine.detach(node)   // 必须 detach，否则重建时重复 attach 抛异常
                }
            }
            recvLock.lock()
            for r in relayRecv.values {
                r.nextScheduleTime = 0
                r.queue.removeAll()
                r.buffered = 0
                r.started = false
                r.fade = 1
                r.lastSample = 0
            }
            recvLock.unlock()
            playerNodes.removeAll()
            outputConnected = false
            // 3) 重建音频会话 +  voice processing
            audioSessionConfigured = false
            ensureAudioReady()
            // 4) 重启播放引擎，恢复在麦上的采集
            guardedAudio { if !playEngine.isRunning { try? playEngine.start() } }
            applyMicCapture()
            if onSeat && micOn && !forceMuted { startAudioSendTimer() }
        }
        emit("onEchoCancellation", ["on": echoCancellation])
    }

    /// 引擎启动的唯二入口都用它。装 input tap 前必须先 stop，装好再 start，
    /// 否则运行中的引擎不会把麦克风数据送给新建的 tap（iOS 上非常常见的静音坑）。
    private func startEngineSafely() {
        guardedAudio {
            if !playEngine.isRunning { try? playEngine.start() }
        }
    }

    /// 兼容旧内部调用点
    private func configureAudioSession() { ensureAudioReady() }

    /// 中断结束 / App 回到前台：完整恢复音频链路。
    /// 旧代码只重装麦克风 tap，漏了"重启引擎 + 让所有 playerNode 重新 play"，
    /// 这正是"麦圈在动（电平在算）但听不到声音"的根因。
    private func reactivateAudio() {
        guard joined else { return }   // 未进房绝不碰音频，避免启动时闪退
        ensureAudioReady()
        guardedAudio {
            if !playEngine.isRunning { try? playEngine.start() }
            // 中断后 playerNode 会停止播放，逐一恢复
            for node in playerNodes.values {
                if !node.isPlaying { node.play() }
            }
        }
        // 中断会丢弃已排程缓冲。把排程游标清零，让消费泵用节点新时间轴重新排程，
        // 避免游标停在过去导致一次性灌入巨量 buffer 或长期静音。
        recvLock.lock()
        for r in relayRecv.values {
            r.nextScheduleTime = 0
            r.fade = 1
        }
        recvLock.unlock()
        if micTapInstalled {
            // 中断后 tap 需重装到当前采集所在的引擎（AEC=playEngine，非AEC=captureEngine）
            guardedAudio {
                if micTapOnPlayEngine { playEngine.inputNode.removeTap(onBus: 0) }
                else { captureEngine.inputNode.removeTap(onBus: 0) }
            }
            micTapInstalled = false
            applyMicCapture()
        }
    }

    private let playbackFormat = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!

    private func setupAudioGraph() {
        guardedAudio { if !playEngine.isRunning { try? playEngine.start() } }
    }

    // MARK: - 麦克风采集：仅 onSeat && micOn && !forceMuted 时运行
    private func applyMicCapture() {
        let shouldCapture = onSeat && micOn && !forceMuted && joined
        if shouldCapture {
            startMicCapture()
            startMeter()
        } else {
            stopMicCapture()
        }
    }

    private func startMicCapture() {
        ensureAudioReady()
        if micTapInstalled { return }
        guardedAudio {
            // 【AEC 分支】回声消除开启时，采集必须挂在"播放引擎"的 inputNode：
            // VPIO 的回声参考取自同一引擎的输出总线（正在播放的对端声音），才能把
            // 麦克风里串进来的对端声音减掉。关闭 AEC 时维持独立 captureEngine（无损、互不打断）。
            let engine: AVAudioEngine
            let input: AVAudioInputNode
            if echoCancellation && voiceProcessingEnabled {
                engine = playEngine
                input = playEngine.inputNode
                micTapOnPlayEngine = true
                // 单引擎方案：停 playEngine 装 tap 会重置其时间轴，必须清空所有对端的
                // 排程游标，否则泵会按旧的大 sampleTime 排程 → 长时间静音。
                recvLock.lock()
                for r in relayRecv.values {
                    r.nextScheduleTime = 0
                    r.queue.removeAll()
                    r.buffered = 0
                    r.started = false
                    r.fade = 1
                }
                recvLock.unlock()
                for node in playerNodes.values { node.stop() }
            } else {
                engine = captureEngine
                input = captureEngine.inputNode
                micTapOnPlayEngine = false
            }
            let hw = input.inputFormat(forBus: 0)
            // 权限未定/被拒时硬件格式可能是 0 采样率，直接装 tap 会抛异常。
            guard hw.sampleRate > 0, hw.channelCount > 0 else { return }
            // 用硬件原生格式 hw 装 tap，再用 onCaptured 手写线性插值重采样到协议 48k。
            // 开 VP 后 inputNode 输出已是 48k 单声道，resampleTo48k 会走零转换快路径。
            inputFormat = hw
            converter = nil
            if engine.isRunning { engine.stop() }
            input.installTap(onBus: 0, bufferSize: 1024, format: hw) { [weak self] buf, _ in
                self?.onCaptured(buffer: buf)
            }
            micTapInstalled = true
            try? engine.start()
            // AEC 模式下若已有对端在播放，重启引擎后需恢复这些 playerNode
            if micTapOnPlayEngine {
                for node in playerNodes.values { if !node.isPlaying { node.play() } }
            }
        }
    }

    private func stopMicCapture() {
        if micTapInstalled {
            guardedAudio {
                let engine: AVAudioEngine = micTapOnPlayEngine ? playEngine : captureEngine
                let input = micTapOnPlayEngine ? playEngine.inputNode : captureEngine.inputNode
                input.removeTap(onBus: 0)
                // AEC 模式下 playEngine 同时承担播放，不能 stop（否则掐断对方声音），
                // 只移除 tap 即可停止采集；非 AEC 的独立采集引擎则可安全 stop。
                if !micTapOnPlayEngine && engine.isRunning { engine.stop() }
            }
            micTapInstalled = false
            micTapOnPlayEngine = false
        }
        levelLock.lock(); selfLevel = 0; levelLock.unlock()
    }

    /// 把硬件原生采样率的单声道 float 序列线性插值重采样到协议 48k。
    /// 与 engine.js 的 floatToPcm16 重采样分支算法完全一致（时长守恒、无电音）。
    private func resampleTo48k(_ input: [Float], from srcRate: Double) -> [Float] {
        if input.isEmpty { return [] }
        if abs(srcRate - sampleRate) < 1 { return input }   // 硬件本就是 48k：零转换
        let ratio = srcRate / sampleRate
        let outLen = max(1, Int(round(Double(input.count) / ratio)))
        var out = [Float](repeating: 0, count: outLen)
        for i in 0..<outLen {
            let pos = Double(i) * ratio
            let i0 = Int(pos)
            let frac = Float(pos - Double(i0))
            let a = i0 < input.count ? input[i0] : 0
            let b = i0 + 1 < input.count ? input[i0 + 1] : 0
            out[i] = a * (1 - frac) + b * frac
        }
        return out
    }

    private func onCaptured(buffer: AVAudioPCMBuffer) {
        // tap 现在是硬件原生格式（可能 48k/44.1k，可能单/双声道）。
        // 取第 0 声道（iOS 内置麦克风第 0 声道即主麦），再手动重采样到 48k。
        guard let ch = buffer.floatChannelData else { return }
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return }
        let raw = Array(UnsafeBufferPointer(start: ch[0], count: frames))
        guard !raw.isEmpty else { return }
        let srcRate = inputFormat?.sampleRate ?? sampleRate
        let pcm = resampleTo48k(raw, from: srcRate)
        guard !pcm.isEmpty else { return }

        var sum: Float = 0
        for v in pcm { sum += v * v }
        let lvl = min(100, Int(sqrt(sum / Float(pcm.count)) * 300))
        levelLock.lock(); selfLevel = lvl; levelLock.unlock()

        guard onSeat && micOn && !forceMuted && joined else { return }
        guard let sock = ws, sock.state == .running else { return }

        var ints = [Int16](repeating: 0, count: pcm.count)
        for i in 0..<pcm.count {
            let v = max(-1, min(1, pcm[i]))
            ints[i] = v < 0 ? Int16(v * 32768) : Int16(v * 32767)
        }
        levelLock.lock()
        sentNonZero = ints.filter { $0 != 0 }.count
        levelLock.unlock()

        // 服务端单帧上限 12288 字符，切成 1024 样本小帧（2732 字符，远低于上限）。
        // 每帧记录它代表的真实音频时长（样本数/采样率），发送循环据此节奏匀速发出，
        // 使发送速度 == 说话速度，避免"30ms突发5帧+70ms空档"造成的咔咔声。
        let frameSize = 1024
        var offset = 0
        audioSendLock.lock()
        while offset < ints.count {
            let end = min(offset + frameSize, ints.count)
            let chunk = Array(ints[offset..<end])
            let bytes = chunk.withUnsafeBytes { Data($0) }
            relaySeq = (relaySeq + 1) & 0xffff
            let dur = Double(chunk.count) / sampleRate
            audioSendQueue.append([
                "type": "audio", "seq": relaySeq,
                "data": bytes.base64EncodedString(), "_dur": dur,
            ])
            offset = end
        }
        // 队列过长说明网络发送跟不上采集，丢弃旧帧防延迟累积。
        // 上限提到 48 帧(≈1s)：给 asyncAfter 调度抖动留足缓冲，避免偶发触顶丢帧造成卡顿。
        if audioSendQueue.count > 48 { audioSendQueue.removeFirst(audioSendQueue.count - 48) }
        audioSendLock.unlock()
        startAudioSendTimer()
    }

    /// 【卡顿根因修复】按每帧真实音频时长逐帧发送，使发送速度 == 说话速度。
    /// 队列空时循环自动暂停（不空转），下次采集入队时重新唤醒。
    /// 用 GCD 后台队列自调度（asyncAfter），不受 RunLoop mode 影响，任何交互下都稳定。
    private func startAudioSendTimer() {
        audioSendLock.lock()
        audioSendActive = true
        if audioSendPumping { audioSendLock.unlock(); return }
        audioSendPumping = true
        audioSendLock.unlock()
        pumpAudioSendQueue()
    }

    private func pumpAudioSendQueue() {
        audioSendLock.lock()
        guard audioSendActive else {
            audioSendPumping = false
            audioSendLock.unlock()
            return
        }
        let item = audioSendQueue.isEmpty ? nil : audioSendQueue.removeFirst()
        let dur = (item?["_dur"] as? Double) ?? (1024.0 / sampleRate)
        if item == nil { audioSendPumping = false }
        audioSendLock.unlock()
        guard var obj = item else { return }
        // 剔除内部字段，只把协议字段发给服务端
        obj.removeValue(forKey: "_dur")
        sendWS(obj)
        levelLock.lock(); sentFrames += 1; levelLock.unlock()
        // 按本帧真实音频时长安排下一帧，并 ×0.9 快 10% 抵消 asyncAfter 的调度开销
        // （每帧实际延迟比设定多 1-3ms，不补偿会逐批积压、约6秒后触顶丢帧→周期性卡顿）。
        // 快 10% 后发完一批 88.9ms < tap 周期 98.8ms，队列持续排空不积压；
        // 最小帧间隔 13.4ms×0.9=12.1ms 仍远大于服务端 5ms 限速，不会丢帧。
        audioSendQueueQueue.asyncAfter(deadline: .now() + dur * 0.9) { [weak self] in
            self?.pumpAudioSendQueue()
        }
    }

    private func stopAudioSendTimer() {
        audioSendLock.lock()
        audioSendActive = false
        audioSendPumping = false
        audioSendQueue.removeAll()
        audioSendLock.unlock()
    }

    // MARK: - 播放：relay 音频入队 + 抖动缓冲 + 排入 AVAudioPlayerNode
    private func pushRelayAudio(from: String, data: String) {
        guard let bytes = Data(base64Encoded: data), bytes.count >= 2 else { return }
        let n = bytes.count / 2
        var floats = [Float](repeating: 0, count: n)
        bytes.withUnsafeBytes { (ptr: UnsafeRawBufferPointer) in
            let ints = ptr.bindMemory(to: Int16.self)
            for i in 0..<n {
                let v = ints[i]
                floats[i] = Float(v) / (v < 0 ? 32768 : 32767)
            }
        }
        var sum: Float = 0
        for v in floats { sum += v * v }
        let lvl = min(100, Int(sqrt(sum / Float(n)) * 300))
        levelLock.lock(); peerLevels[from] = lvl; levelLock.unlock()

        recvLock.lock()
        var r = relayRecv[from]
        if r == nil { r = RelayRecv(); relayRecv[from] = r! }
        r!.queue.append(floats)
        r!.buffered += floats.count
        // 消费端驱动：攒够 20ms 就开始出声（由 40ms 降下来），减少首句被吞/启动延迟。
        if !r!.started && r!.buffered >= Int(sampleRate * 0.02) { r!.started = true }
        recvLock.unlock()

        // 播放由独立的消费泵按硬件节奏匀速驱动，不随本帧到达时刻 schedule。
        startPlaybackPump()
        if meterTimer == nil { startMeter() }
    }

    /// 启动消费端播放泵（幂等）。固定 20ms 周期，把所有已 started 的对端音频
    /// 以固定分片、精确 sampleTime 排入各自 playerNode，首尾相接无间隙。
    private func startPlaybackPump() {
        if playbackPumpActive { return }
        playbackPumpActive = true
        let t = DispatchSource.makeTimerSource(queue: playbackPumpQueue)
        // 20ms 周期，每 tick 为每个对端排入一个 20ms 分片；稳态下恰好跟上播放速率。
        t.schedule(deadline: .now() + 0.02, repeating: 0.02)
        t.setEventHandler { [weak self] in
            guard let self = self else { return }
            self.recvLock.lock()
            let ids = self.relayRecv.filter { $0.value.started }.map { $0.key }
            self.recvLock.unlock()
            for id in ids { self.pumpOneFrame(for: id) }
        }
        playbackPump = t
        t.resume()
    }

    private func stopPlaybackPump() {
        playbackPump?.cancel()
        playbackPump = nil
        playbackPumpActive = false
    }

    /// 消费端驱动（最终版）：用 playerNode 自身播放时钟精确排程，彻底去掉 completionHandler。
    /// - 每 tick 读节点当前 sampleTime，算出"已排程但还没播完"的量，只补差额到前瞻目标。
    /// - 用绝对 sampleTime 首尾相接排程（at: AVAudioTime），节奏由音频硬件锁定，与 GCD tick 抖动无关。
    /// - 这正是 Web engine.js onaudioprocess 的模型：硬件时钟驱动消费，网络抖动只影响缓冲不影响节奏。
    /// - 欠流用 lastSample 平滑淡出（含缺口预扣减，逐行对齐 Web），绝不硬填 0 → 无电音。
    private func pumpOneFrame(for id: String) {
        let chunkFrames = Int(sampleRate * 0.02)          // 20ms 分片
        // 【延迟优化】前瞻由 8 片(160ms)降到 6 片(120ms)：端到端缓冲延迟减少约 60ms。
        // 保留 6 片仍足以吸收常规网络抖动，不会退回"突发+空档"的卡顿。
        let aheadFrames = chunkFrames * 6
        let gain: Float = deafen ? 0 : Float(volume) / 100.0

        guardedAudio {
            ensurePlayer(for: id)
            guard let node = playerNodes[id] else { return }

            // 节点当前真实播放位置（音频硬件时钟）。首帧 node 刚 play 时可能拿不到，
            // 用 playerTime(forNodeTime:) 转换；拿不到就按 0 处理（此时 nextScheduleTime 也是 0）。
            var playedSamples: AVAudioFramePosition = 0
            if let last = node.lastRenderTime,
               let ptime = node.playerTime(forNodeTime: last) {
                playedSamples = ptime.sampleTime
            }

            recvLock.lock()
            guard let r = relayRecv[id], r.started else { recvLock.unlock(); return }

            // 时钟异常保护：中断恢复后游标可能落后于节点时间，直接对齐，避免一次性排入巨量 buffer。
            if r.nextScheduleTime < playedSamples { r.nextScheduleTime = playedSamples }
            let queued = r.nextScheduleTime - playedSamples
            let needFrames = aheadFrames - Int(queued)
            guard needFrames > 0 else { recvLock.unlock(); return }

            // 只补齐差额（按 20ms 分片向下取整），首尾相接。
            var toSchedule: [(buf: AVAudioPCMBuffer, time: AVAudioTime)] = []
            var scheduled = 0
            while scheduled + chunkFrames <= needFrames {
                var out = [Float](repeating: 0, count: chunkFrames)
                var filled = 0
                // 从抖动缓冲精确取数（样本守恒）
                while filled < chunkFrames, let first = r.queue.first {
                    let avail = first.count - r.qpos
                    if avail <= 0 { r.queue.removeFirst(); r.qpos = 0; continue }
                    let take = min(chunkFrames - filled, avail)
                    for i in 0..<take { out[filled + i] = first[r.qpos + i] }
                    r.qpos += take; filled += take; r.buffered -= take
                    r.lastSample = out[filled - 1]; r.fade = 1
                    if r.qpos >= first.count { r.queue.removeFirst(); r.qpos = 0 }
                }
                // 欠流：逐行对齐 Web engine.js 的淡出（先按缺口长度预扣 fade，再逐样本递减）。
                // 绝不硬填 0（静音→声音硬跳 = 电音）。
                if filled < chunkFrames {
                    let fadeStep: Float = 1.0 / Float(max(1, Int(sampleRate * 0.01)))
                    let gap = chunkFrames - filled
                    var f = max(0, r.fade - fadeStep * Float(gap))
                    let s = r.lastSample
                    for i in filled..<chunkFrames {
                        out[i] = s * f
                        f = max(0, f - fadeStep)
                    }
                    r.fade = 0
                }
                for i in 0..<chunkFrames { out[i] *= gain }

                let atSample = r.nextScheduleTime
                r.nextScheduleTime += AVAudioFramePosition(chunkFrames)
                scheduled += chunkFrames

                guard let buf = AVAudioPCMBuffer(pcmFormat: playbackFormat, frameCapacity: AVAudioFrameCount(chunkFrames)) else { continue }
                buf.frameLength = AVAudioFrameCount(chunkFrames)
                if let ch = buf.floatChannelData {
                    for i in 0..<chunkFrames { ch[0][i] = out[i] }
                }
                toSchedule.append((buf, AVAudioTime(sampleTime: atSample, atRate: sampleRate)))
            }
            recvLock.unlock()

            // 绝对 sampleTime 排程：每个 buffer 精确接在上一 buffer 之后，由硬件时钟播放。
            // 不用 completionHandler → 消除其回调时机不精确导致的偶发欠流电音。
            for item in toSchedule {
                node.scheduleBuffer(item.buf, at: item.time, options: [], completionHandler: nil)
            }
        }
    }

    /// 确保对端播放节点存在并处于播放状态。
    private func ensurePlayer(for id: String) {
        // 节点存在且正在播放就直接返回；中断后 isPlaying 会变 false，需重新 play。
        if let node = playerNodes[id], node.isPlaying { return }
        // 【播放加固】先确保音频会话处于 active：来电/后台/路由切换会把会话置为非 active，
        // 旧代码直接 node.play() 但会话已停 → 电平在算（麦圈动）却完全没有声音。
        ensureAudioReady()
        guardedAudio {
            let node: AVAudioPlayerNode
            if let existing = playerNodes[id] {
                node = existing
            } else {
                node = AVAudioPlayerNode()
                playEngine.attach(node)
                playEngine.connect(node, to: playEngine.mainMixerNode, format: playbackFormat)
                playerNodes[id] = node
                // 新节点时间轴从 0 开始，排程游标也归零，保证首个 buffer 从节点时间 0 精确排入。
                recvLock.lock()
                relayRecv[id]?.nextScheduleTime = 0
                relayRecv[id]?.lastSample = 0
                relayRecv[id]?.fade = 1
                recvLock.unlock()
            }
            // 显式确保 mainMixer → 输出已连接（只连一次，避免重复连接抛异常）
            if !outputConnected {
                try? playEngine.connect(playEngine.mainMixerNode, to: playEngine.outputNode, format: nil)
                outputConnected = true
            }
            if !playEngine.isRunning { try? playEngine.start() }
            if !node.isPlaying { node.play() }
        }
    }

    /// 移除对端播放节点（离房/对端退出）。
    private func removePlayer(for id: String) {
        guard let node = playerNodes.removeValue(forKey: id) else { return }
        guardedAudio {
            node.stop()
            playEngine.detach(node)
        }
        recvLock.lock()
        relayRecv.removeValue(forKey: id)
        recvLock.unlock()
    }

    // MARK: - 电平定时器（120ms 上报，与 engine.js 一致）
    private func startMeter() {
        if meterTimer != nil { return }
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.levelLock.lock()
            var levels: [String: Int] = ["self": self.selfLevel]
            for (id, l) in self.peerLevels { levels[id] = l }
            self.levelLock.unlock()
            self.emit("onLevels", ["levels": levels])
        }
    }
    private func stopMeter() { meterTimer?.invalidate(); meterTimer = nil }

    // MARK: - 诊断（对齐 engine.js 的 onDiagnose 字段）
    private func diagnose() {
        recvLock.lock(); let receivers = relayRecv.count; recvLock.unlock()
        levelLock.lock(); let sl = selfLevel; levelLock.unlock()
        var peerArr: [[String: Any]] = []
        for (id, p) in peers {
            peerArr.append([
                "id": id, "conn": "relay", "ice": "-", "route": "relay",
                "levels": peerLevels[id] ?? 0, "name": p["name"] ?? "",
            ])
        }
        let hwFmt = captureEngine.inputNode.inputFormat(forBus: 0)
        let inRate = hwFmt.sampleRate
        levelLock.lock(); let nz = sentNonZero; let nf = sentFrames; levelLock.unlock()
        audioSendLock.lock(); let qlen = audioSendQueue.count; audioSendLock.unlock()
        emit("onDiagnose", [
            "joined": joined, "selfId": selfId, "onSeat": onSeat, "micOn": micOn,
            "forceMuted": forceMuted, "deafen": deafen, "volume": volume,
            "selfLevel": sl, "audioCtx": "native-running", "peers": peerArr,
            "relay": ["mode": true, "sending": micTapInstalled, "receivers": receivers, "seq": relaySeq,
                      "engine": playEngine.isRunning, "capEngine": captureEngine.isRunning, "inRate": inRate,
                      "inChannels": hwFmt.channelCount, "sentNonZero": nz, "sentFrames": nf,
                      "queue": qlen, "timer": audioSendActive],
        ])
    }

    deinit {
        ws?.cancel()
        meterTimer?.invalidate()
        rttTimer?.invalidate()
        reconnectTimer?.invalidate()
        connectTimer?.invalidate()
        audioSendActive = false
        audioSendPumping = false
    }
}
