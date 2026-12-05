import SwiftUI
import AVFoundation

private final class PreviewSurface: NSView {
    let video = AVCaptureVideoPreviewLayer()
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        video.videoGravity = .resizeAspect
        layer?.addSublayer(video)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        video.frame = bounds
        CATransaction.commit()
    }
}

private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    func makeNSView(context: Context) -> PreviewSurface {
        let view = PreviewSurface(frame: .zero)
        view.video.session = session
        if let connection = view.video.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        return view
    }
    func updateNSView(_ view: PreviewSurface, context: Context) {}
    static func dismantleNSView(_ view: PreviewSurface, coordinator: ()) { view.video.session = nil }
}

private let canvas = Color(red: 0.055, green: 0.094, blue: 0.085)
private let surface = Color(red: 0.09, green: 0.15, blue: 0.13)
private let panelEdge = Color.white.opacity(0.12)
private let mint = Color(red: 0.69, green: 0.93, blue: 0.78)
private let muted = Color(red: 0.68, green: 0.75, blue: 0.70)

private struct Panel: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(18).background(surface).clipShape(RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(panelEdge))
    }
}
private struct StatusDot: View {
    let title: String
    let color: Color
    var body: some View {
        HStack(spacing: 7) { Circle().fill(color).frame(width: 7, height: 7); Text(title).font(.callout) }
            .padding(.horizontal, 11).padding(.vertical, 5)
            .background(color.opacity(0.10), in: Capsule()).foregroundStyle(color)
    }
}

struct MenuPanel: View {
    @ObservedObject var model: Monitor
    let openConsole: () -> Void
    @State private var showPairing = false
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Mac Sentry").font(.system(size: 21, weight: .bold)).tracking(-0.6)
                Spacer()
                Image(systemName: "viewfinder").foregroundStyle(mint)
            }
            HStack(spacing: 7) {
                Circle().fill(model.phase == .watching ? mint : muted).frame(width: 7, height: 7)
                Text(model.phase == .watching ? "采集中 · " + model.resolution : model.title)
            }.font(.callout).foregroundStyle(model.phase == .watching ? mint : muted)
            Divider().overlay(panelEdge)
            Button {
                if model.phase == .idle { model.start() } else { model.stop() }
            } label: {
                Text(model.phase == .idle ? "开始采集" : model.phase == .starting ? "取消开启" : "停止采集")
                    .font(.callout.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                    .background(mint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
            }.buttonStyle(.plain).disabled(model.phase == .stopping)
            Toggle("收录 Mac 麦克风", isOn: $model.useMic).disabled(model.phase != .idle)
            Text("仅实时监看 · 不保存录像").font(.caption).foregroundStyle(muted)
            if !model.issue.isEmpty {
                Text(model.issue).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Divider().overlay(panelEdge)
            DisclosureGroup("iPhone 实时监看", isExpanded: $showPairing) {
                VStack(alignment: .leading, spacing: 10) {
                    if let qr = model.qr {
                        Image(nsImage: qr).interpolation(.none).resizable().scaledToFit()
                            .frame(width: 152, height: 152).padding(12).background(.white, in: RoundedRectangle(cornerRadius: 8))
                            .frame(maxWidth: .infinity).accessibilityLabel("手机配对二维码")
                        Text("手机与 Mac 连接同一 Wi-Fi，扫码打开。").font(.caption).foregroundStyle(muted)
                        Button(copied ? "已复制" : "复制配对链接") {
                            NSPasteboard.general.clearContents()
                            copied = NSPasteboard.general.setString(model.pairURL, forType: .string)
                        }
                    } else {
                        Text("开启采集后显示配对码。").font(.callout).foregroundStyle(muted)
                    }
                }.padding(.top, 12)
            }
            HStack {
                Button("打开控制台", action: openConsole)
                Spacer()
                Button("退出") { NSApp.terminate(nil) }
            }.font(.caption).buttonStyle(.plain).foregroundStyle(muted)
        }.padding(22).frame(width: 320).background(surface).foregroundStyle(.white)
            .tint(mint).toggleStyle(.checkbox).preferredColorScheme(.dark)
            .onChange(of: model.pairURL) { _, _ in copied = false }
    }
}

struct Dashboard: View {
    @ObservedObject var model: Monitor
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Image(systemName: "viewfinder.circle.fill").font(.system(size: 34)).foregroundStyle(mint)
                Text("Mac Sentry").font(.system(size: 28, weight: .bold)).tracking(-1)
                Spacer()
                StatusDot(title: model.title, color: model.phase == .watching ? mint : muted)
            }
            Text("此刻的画面，随时在手机查看。").font(.callout).foregroundStyle(muted).padding(.top, -12)
            if !model.issue.isEmpty {
                HStack(alignment: .top) {
                    Image(systemName: "exclamationmark.circle")
                    Text(model.issue).textSelection(.enabled)
                    Spacer()
                    Button { model.issue = "" } label: { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel("关闭提示")
                }.font(.callout).foregroundStyle(Color(red: 1, green: 0.83, blue: 0.66))
                    .padding(10).background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
            ScrollViewReader { reader in
                ScrollView {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 14) { preview; controls }
                        VStack(alignment: .leading, spacing: 14) { pairing; network }.frame(width: 246)
                    }.padding(1).id("monitor-top")
                }.onChange(of: model.pairURL) { _, _ in reader.scrollTo("monitor-top", anchor: .top) }
            }
        }.padding(24).background(canvas).foregroundStyle(.white)
            .preferredColorScheme(.dark).tint(mint)
            .frame(minWidth: 800, minHeight: 570)
            .onChange(of: model.pairURL) { _, _ in copied = false }
    }
    private var preview: some View {
        ZStack {
            Rectangle().fill(Color(red: 0.035, green: 0.065, blue: 0.056))
            if model.phase == .watching {
                CameraPreview(session: model.capture.session)
                    .accessibilityLabel("Mac 摄像头实时预览")
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "viewfinder").font(.system(size: 40, weight: .light)).foregroundStyle(mint.opacity(0.75))
                    Text(model.phase == .idle ? "摄像头待机" : "等待摄像头画面").font(.title3.weight(.semibold))
                    Text(model.phase == .idle ? "开启监看后，可用手机扫码查看" : "请保持 Mac 开盖并处于唤醒状态").font(.callout).foregroundStyle(muted)
                }
            }
        }.aspectRatio(16/9, contentMode: .fit)
            .overlay(alignment: .topLeading) {
                if model.phase == .watching {
                    Label(model.cameraName, systemImage: "video.fill").font(.caption).padding(7)
                        .background(.black.opacity(0.66), in: Capsule()).padding(10)
                }
            }.clipShape(RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(panelEdge))
            .overlay(alignment: .bottomTrailing) {
                if model.phase == .watching {
                    Text("采集 " + model.resolution).font(.system(size: 11, design: .monospaced))
                        .padding(7).background(.black.opacity(0.66), in: Capsule()).padding(10)
                }
            }
    }
    private var controls: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("监看设置").font(.headline); Spacer()
                Button {
                    if model.phase == .idle { model.start() } else { model.stop() }
                } label: {
                    Label(model.phase == .idle ? "开启监看" : (model.phase == .starting ? "取消开启" : "停止监看"),
                          systemImage: model.phase == .idle ? "play.fill" : "stop.fill")
                    .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 13).padding(.vertical, 7)
                    .foregroundStyle(canvas).background(model.phase == .watching ? .white : mint, in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).disabled(model.phase == .stopping)
            }
            Divider().overlay(panelEdge)
            Text("720p · 最高 30 fps").font(.callout.weight(.medium)).foregroundStyle(mint)
            Text("仅实时传输，不保存录像。网络较慢时，可在手机开启低带宽模式。")
                .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            Toggle("收录声音", isOn: $model.useMic).disabled(model.phase != .idle)
            if model.useMic {
                HStack {
                    Picker("麦克风", selection: $model.microphoneID) {
                        ForEach(model.microphones, id: \.uniqueID) { device in
                            Text(device.localizedName).tag(device.uniqueID)
                        }
                    }.disabled(model.phase != .idle)
                    Button { model.refreshMicrophones() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.plain).disabled(model.phase != .idle).accessibilityLabel("刷新麦克风")
                }
            }
        }.toggleStyle(.switch).controlSize(.small)
            .modifier(Panel())
    }
    private var pairing: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("手机配对", systemImage: "qrcode").font(.headline)
            if let qr = model.qr {
                Image(nsImage: qr).interpolation(.none).resizable().scaledToFit()
                    .frame(width: 150, height: 150).padding(16).background(.white, in: RoundedRectangle(cornerRadius: 8))
                    .frame(maxWidth: .infinity).accessibilityLabel("手机配对二维码")
                Text("用手机相机扫码，在浏览器打开。").font(.callout).foregroundStyle(muted)
                Button(copied ? "已复制配对链接" : "复制配对链接") {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(model.pairURL, forType: .string)
                }
                Button("在本机验证连接") {
                    if let url = URL(string: model.pairURL) { NSWorkspace.shared.open(url) }
                }.font(.callout)
            } else {
                HStack { Spacer(); Image(systemName: "qrcode.viewfinder").font(.system(size: 65, weight: .ultraLight))
                    .foregroundStyle(muted.opacity(0.7)).padding(.vertical, 14); Spacer() }
                Text("开启监看后显示二维码。手机和 Mac 需连到同一 Wi-Fi 或私人组网。").font(.callout).foregroundStyle(muted)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
    }
    private var network: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Label("连接网络", systemImage: "network").font(.headline); Spacer()
                Button { model.refreshNetworks() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).disabled(model.phase != .idle).accessibilityLabel("刷新网络") }
            if model.addresses.isEmpty {
                Text("未找到可用的局域网地址").font(.callout).foregroundStyle(muted)
            } else {
                Picker("网络地址", selection: $model.ip) {
                    ForEach(model.addresses, id: \.self) { address in
                        Text(address.ip + " · " + address.name).tag(address.ip)
                    }
                }.labelsHidden().disabled(model.phase != .idle)
            }
            Text("本地 HTTP 连接，请使用可信 Wi-Fi。在外查看时选择私人 VPN 的地址。")
                .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
    }
}
