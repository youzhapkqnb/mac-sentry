import AppKit
import AVFoundation
import Combine
import CoreImage.CIFilterBuiltins

enum Phase { case idle, starting, watching, stopping }

final class Monitor: ObservableObject {
    let feed = LiveFeed()
    lazy var capture = Capture(feed: feed)
    @Published var phase = Phase.idle
    @Published var addresses = LANAddress.available()
    @Published var ip = ""
    @Published var useMic = UserDefaults.standard.bool(forKey: "microphone")
    @Published var microphones = Capture.microphones()
    @Published var microphoneID = ""
    @Published var cameraName = ""
    @Published var resolution = "等待画面"
    @Published var pairURL = ""
    @Published var qr: NSImage?
    @Published var issue = ""
    private var server: LocalServer?
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var generation = UUID()
    private var stopCallbacks: [() -> Void] = []
    private var watchingSince = Date()

    init() {
        let saved = UserDefaults.standard.string(forKey: "networkAddress")
        ip = addresses.first(where: { $0.ip == saved })?.ip ?? addresses.first?.ip ?? ""
        let savedMic = UserDefaults.standard.string(forKey: "microphoneID")
        microphoneID = microphones.first(where: { $0.uniqueID == savedMic })?.uniqueID ?? microphones.first?.uniqueID ?? ""
        capture.onFailure = { [weak self] text in DispatchQueue.main.async {
            self?.issue = text
            self?.stop()
        }}
    }
    var title: String {
        switch phase {
        case .idle: return "待机"
        case .starting: return "正在开启"
        case .watching: return "实时监看"
        case .stopping: return "正在停止"
        }
    }
    func refreshNetworks() {
        addresses = LANAddress.available()
        if !addresses.contains(where: { $0.ip == ip }) { ip = addresses.first?.ip ?? "" }
    }
    func refreshMicrophones() {
        microphones = Capture.microphones()
        if !microphones.contains(where: { $0.uniqueID == microphoneID }) {
            microphoneID = microphones.first?.uniqueID ?? ""
        }
    }
    func start() {
        guard phase == .idle else { return }
        refreshNetworks()
        refreshMicrophones()
        issue = ""
        guard !ip.isEmpty else { issue = "请先连接 Wi-Fi、有线局域网或私人组网，再点刷新。"; return }
        UserDefaults.standard.set(useMic, forKey: "microphone")
        UserDefaults.standard.set(ip, forKey: "networkAddress")
        UserDefaults.standard.set(microphoneID, forKey: "microphoneID")
        generation = UUID()
        let run = generation
        phase = .starting
        permission(.video) { [weak self] granted in
            guard let self, self.generation == run else { return }
            guard granted else { self.issue = "请在「系统设置 → 隐私与安全性 → 摄像头」允许 Mac Sentry 使用摄像头。"; self.stop(); return }
            if self.useMic {
                self.permission(.audio) { [weak self] granted in
                    guard let self, self.generation == run else { return }
                    guard granted else { self.issue = "请允许麦克风权限，或关闭「收录声音」后重试。"; self.stop(); return }
                    self.startCapture(run)
                }
            } else { self.startCapture(run) }
        }
    }
    private func permission(_ type: AVMediaType, then completion: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: type) {
        case .authorized: completion(true)
        case .notDetermined: AVCaptureDevice.requestAccess(for: type) { ok in DispatchQueue.main.async { completion(ok) } }
        default: completion(false)
        }
    }
    private func startCapture(_ run: UUID) {
        capture.start(microphone: useMic, microphoneID: microphoneID) { [weak self] result in DispatchQueue.main.async {
            guard let self, self.generation == run else { return }
            switch result {
            case .success(let camera):
                self.cameraName = camera
                self.startServer(run)
            case .failure(let error):
                self.issue = error.localizedDescription; self.stop()
            }
        }}
    }
    private func startServer(_ run: UUID) {
        do {
            guard let pageURL = Bundle.main.url(forResource: "viewer", withExtension: "html") else { throw SentryError("缺少手机监看页面。") }
            let service = try LocalServer(ip: ip, feed: feed, page: Data(contentsOf: pageURL))
            service.onReady = { [weak self] url in DispatchQueue.main.async {
                guard let self, self.generation == run else { return }
                self.pairURL = url; self.qr = Self.qrImage(url); self.phase = .watching
                self.watchingSince = Date()
                self.activity = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiatedAllowingIdleSystemSleep],
                                        reason: "Mac Sentry 正在监看摄像头")
                self.timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.updateStatus() }
            }}
            service.onError = { [weak self] text in DispatchQueue.main.async {
                guard let self, self.generation == run else { return }
                self.issue = "手机服务无法连接所选网络：" + text
                self.stop()
            }}
            server = service; service.start()
        } catch { issue = error.localizedDescription; stop() }
    }
    private func updateStatus() {
        let state = feed.status()
        resolution = state.width > 0 ? "\(state.width) × \(state.height) · \(Int(state.fps.rounded())) fps" : "等待画面"
        let lastFrame = state.frameTime > 0 ? state.frameTime : watchingSince.timeIntervalSince1970
        if Date().timeIntervalSince1970 - lastFrame > 15 {
            issue = "摄像头超过 15 秒未提供画面，已停止监看。请检查 Mac 是否休眠或摄像头被占用，然后重新开启。"
            stop()
            return
        }
    }
    func stop(_ completed: @escaping () -> Void = {}) {
        guard phase != .idle else { completed(); return }
        stopCallbacks.append(completed)
        guard phase != .stopping else { return }
        phase = .stopping; generation = UUID()
        server?.stop(); server = nil
        pairURL = ""; qr = nil; timer?.invalidate(); timer = nil
        resolution = "等待画面"
        if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
        capture.stop { [weak self] in
            guard let self else { return }
            self.phase = .idle
            let callbacks = self.stopCallbacks; self.stopCallbacks.removeAll()
            callbacks.forEach { $0() }
        }
    }
    static func qrImage(_ value: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(value.utf8); filter.correctionLevel = "M"
        guard let source = filter.outputImage else { return nil }
        let scaled = source.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        guard let cg = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cg, size: scaled.extent.size)
    }
}
