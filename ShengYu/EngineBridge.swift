import Foundation
import WebKit
import AVFoundation
import SwiftUI

/// 引擎回调事件：Swift 层用一个闭包统一接收，SwiftUI 视图按需订阅。
/// event 对应 engine.js 里 bridge('onXxx', obj) 的 onXxx。
final class EngineBridge: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {

    static let shared = EngineBridge()

    /// 事件回调（主线程）：(event, JSON 字符串)
    var onEvent: ((String, String) -> Void)?
    /// 引擎就绪后触发，用于刷新 UI 状态
    @Published var engineReady = false

    var webView: WKWebView!
    private var pendingCalls: [String] = []
    private let defaults = UserDefaults.standard

    // MARK: - 可配置服务器 / 访问码（持久化）
    // 默认值从 UserDefaults 读取；didSet 只在 init 之后的用户改动时触发，
    // 避免 init 中赋值触发 didSet 访问 self（Swift 不允许 super.init 前用 self）。
    @Published var serverUrl: String = UserDefaults.standard.string(forKey: "sy_server") ?? "https://a6f70ad8f98563b54.app.workbuddy.host" {
        didSet { defaults.set(serverUrl, forKey: "sy_server"); reloadEngine() }
    }
    @Published var shareCode: String = UserDefaults.standard.string(forKey: "sy_code") ?? "RPJ2CPK2HK" {
        didSet { defaults.set(shareCode, forKey: "sy_code"); reloadEngine() }
    }

    private let defServer = "https://a6f70ad8f98563b54.app.workbuddy.host"
    private let defCode = "RPJ2CPK2HK"

    override init() {
        super.init()
        buildWebView()
        // 来电/切后台/其他 App 抢占音频后，会话被中断；恢复时重新激活，
        // 否则回到房间后会出现"双方都听不见"。
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] note in
            guard let self = self,
                  let info = note.userInfo,
                  let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw),
                  type == .ended else { return }
            self.activateAudioSession()
        }
        // 回到前台（解锁/切后台回来）时重新激活音频会话并解锁 Web Audio。
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.activateAudioSession()
        }
    }

    private func buildWebView() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = false
        // 允许 WKWebView 内 getUserMedia（iOS 14.3+），麦克风权限由系统弹窗授权
        config.suppressesIncrementalRendering = false

        let content = WKUserContentController()
        // 注入 NativeBridge：引擎通过 window.NativeBridge.emit(event, json) 回传
        let bridgeJS = """
        (function(){
          if (!window.NativeBridge) {
            window.NativeBridge = {
              emit: function(event, json){
                try { window.webkit.messageHandlers.nativeBridge.postMessage({event: event, json: json || '{}'}); }
                catch(e){}
              }
            };
          }
          // ===== 根治 iOS AudioContext: interrupted =====
          // iOS WebKit 在音频会话被重配/系统中断时，把 AudioContext 置为 interrupted，
          // 此时所有 ScriptProcessor 回调冻结（采集/播放全停），且直接 resume() 无效；
          // 系统恢复时它会先转 suspended，我们在 statechange 里立刻 resume 把回调拉起来。
          window.__syCtxs = [];
          (function hookAC(){
            var AC = window.AudioContext || window.webkitAudioContext;
            if (!AC || AC.__syHooked) return;
            function Hooked(opts){
              var ctx = new AC(opts);
              try {
                window.__syCtxs.push(ctx);
                ctx.addEventListener('statechange', function(){
                  var st = ctx.state;
                  if (st === 'suspended' || st === 'interrupted') {
                    try { ctx.resume(); } catch(e){}
                    setTimeout(function(){ try { if (ctx.state !== 'running') ctx.resume(); } catch(e){} }, 150);
                  }
                });
              } catch(e){}
              return ctx;
            }
            Hooked.prototype = AC.prototype;
            try { Object.defineProperty(Hooked, '__syHooked', {value: true}); } catch(e){}
            try { window.AudioContext = Hooked; } catch(e){}
            try { window.webkitAudioContext = Hooked; } catch(e){}
          })();
          // 原生层调用：强制把所有非 running 的 AudioContext 拉回运行（含 interrupted 恢复）
          window.__forceResumeAudio = function(){
            var ctxs = window.__syCtxs || [];
            var n = 0;
            function tick(){
              n++;
              var pending = false;
              for (var i=0;i<ctxs.length;i++){
                var c = ctxs[i];
                if (c.state !== 'running') { pending = true; try { c.resume(); } catch(e){} }
              }
              if (pending && n < 10) setTimeout(tick, 150);
            }
            tick();
            if (window.VoiceEngine && typeof VoiceEngine.resumeAudio === 'function') {
              try { VoiceEngine.resumeAudio(); } catch(e){}
            }
          };
          function unlock(){ if (window.__forceResumeAudio) window.__forceResumeAudio(); }
          document.addEventListener('touchend', unlock, true);
          document.addEventListener('click', unlock, true);
        })();
        """
        let script = WKUserScript(source: bridgeJS, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        content.addUserScript(script)
        content.add(self, name: "nativeBridge")
        config.userContentController = content

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = self
        wv.uiDelegate = self
        // 【根治 iOS 无声】不能 isHidden=true，也不能 1x1+近乎透明。
        // iOS WebKit 判定页面"不可见/后台"后会冻结 AudioContext，ScriptProcessorNode
        // 的采集与播放回调全部停摆 → 双方互相听不到、电平恒 0（麦圈不动）。
        // 改为：WebView 铺满屏幕、背景透明、置于 UI 最底层被遮住、禁用点击，
        // 始终保持"可见活跃"，AudioContext 才不会被冻结。
        wv.isHidden = false
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.isScrollEnabled = false
        wv.scrollView.backgroundColor = .clear
        self.webView = wv
        loadEngine()
    }

    /// 加载引擎页面（带访问码 + 破缓存时间戳）
    func loadEngine() {
        guard let wv = webView else { return }
        var base = serverUrl
        if let q = base.firstIndex(of: "?") { base = String(base[..<q]) }
        while base.hasSuffix("/") { base.removeLast() }
        var url = base + "/engine.html?_v=" + String(Int(Date().timeIntervalSince1970 * 1000))
        if !shareCode.isEmpty {
            let encoded = shareCode.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? shareCode
            url += "&sharecode=" + encoded
        }
        if let u = URL(string: url) {
            wv.load(URLRequest(url: u))
        }
    }

    func reloadEngine() {
        engineReady = false
        pendingCalls.removeAll()
        loadEngine()
    }

    // MARK: - WKScriptMessageHandler：接收引擎事件
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let event = body["event"] as? String else { return }
        let json = body["json"] as? String ?? "{}"
        DispatchQueue.main.async {
            if event == "onEngineReady" {
                self.engineReady = true
                for c in self.pendingCalls { self.webView.evaluateJavaScript(c, completionHandler: nil) }
                self.pendingCalls.removeAll()
            }
            self.onEvent?(event, json)
        }
    }

    // MARK: - 调用引擎 API（引擎未就绪时缓存，就绪后补发）
    func call(_ js: String) {
        let expr = "VoiceEngine." + js
        DispatchQueue.main.async {
            if self.engineReady {
                self.webView.evaluateJavaScript(expr, completionHandler: nil)
            } else {
                self.pendingCalls.append(expr)
            }
        }
    }

    /// JS 字符串转义（参数安全传递）
    static func jsStr(_ s: String) -> String {
        let escaped = s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
        return "\"\(escaped)\""
    }

    // MARK: - 音频会话：iOS 用 AVAudioSession 播放/采集（媒体通道，避免通话音量条）
    // 会话类别/采样率只在首次配置。反复 setCategory/setPreferredSampleRate 会触发
    // 音频路由重建，把 WebKit 的 AudioContext 打成 interrupted（诊断里就是这状态），
    // 一旦 interrupted，采集/播放的 ScriptProcessor 回调全部停摆 → 双方互相听不到。
    private var audioSessionConfigured = false
    func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        if !audioSessionConfigured {
            // .allowBluetooth 与 .allowBluetoothA2DP 互斥，只保留 HFP 蓝牙语音。
            do {
                try session.setCategory(.playAndRecord, mode: .default,
                                        options: [.defaultToSpeaker, .allowBluetooth])
            } catch {
                try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            }
            // 采样率与 relay(48k) 对齐，仅首次设置
            try? session.setPreferredSampleRate(48000)
            audioSessionConfigured = true
        }
        // setActive 幂等，可安全重复调用
        do {
            try session.setActive(true, options: [.notifyOthersOnDeactivation])
        } catch {
            print("AVAudioSession setActive failed: \(error)")
        }
        // 强制恢复所有 AudioContext（含 interrupted → suspended → running）
        forceResumeAudio()
    }

    /// 只做轻量 JS 解锁，绝不重配 AVAudioSession
    private func forceResumeAudio() {
        webView?.evaluateJavaScript("window.__forceResumeAudio && window.__forceResumeAudio()", completionHandler: nil)
    }

    func deactivateAudioSession() {
        stopAudioKeepAlive()
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch { /* ignore */ }
    }

    // MARK: - 音频会话保活
    // 注意：这里只做轻量 JS 解锁，绝不能调用 activateAudioSession/setCategory。
    // 反复重配音频会话会把 AudioContext 打成 interrupted（诊断里就是这状态），
    // 那正是"双方互相听不到"的根因。会话激活交给进房/权限/中断恢复的幂等调用。
    private var audioKeepAlive: Timer?
    func startAudioKeepAlive() {
        stopAudioKeepAlive()
        audioKeepAlive = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.forceResumeAudio()
        }
    }
    func stopAudioKeepAlive() {
        audioKeepAlive?.invalidate()
        audioKeepAlive = nil
    }

    // MARK: - WKUIDelegate：麦克风权限只弹一次系统授权，之后自动同意网页请求
    // iOS 上 WKWebView 的 getUserMedia 默认每次都弹"某网址想使用麦克风"，
    // 实现此回调后：App 已获系统麦克风权限就直接 grant，不再重复弹窗。
    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        switch AVAudioSession.sharedInstance().recordPermission {
        case .granted:
            // 已授权也必须确保音频会话处于 playAndRecord，否则采集轨静音。
            self.activateAudioSession()
            decisionHandler(.grant)
        case .denied:
            decisionHandler(.deny)
        case .undetermined:
            // 首次：请求系统授权，用户同意后本次也 grant
            AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
                if granted { self?.activateAudioSession() }
                decisionHandler(granted ? .grant : .deny)
            }
        @unknown default:
            decisionHandler(.grant)
        }
    }

    // MARK: - WKNavigationDelegate
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        print("engine load failed: \(error)")
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // 页面加载完成，engine.js 会发 onEngineReady
    }
}
