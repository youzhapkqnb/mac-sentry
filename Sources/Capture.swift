import AVFoundation
import CoreAudio

final class Capture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    let queue = DispatchQueue(label: "cn.local.macsentry.capture", qos: .userInitiated)
    let session = AVCaptureSession()
    let feed: LiveFeed
    private let encoder = FrameEncoder()
    var onFailure: (String) -> Void = { _ in }

    private var active = false
    private var microphone = false
    private var microphoneName = ""
    private var lastCompactFrame = -Double.infinity
    private var observers: [NSObjectProtocol] = []
    init(feed: LiveFeed) { self.feed = feed }

    static func microphones() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified)
            .devices.sorted {
                ($0.transportType == kAudioDeviceTransportTypeBuiltIn ? 0 : 1, $0.localizedName)
                    < ($1.transportType == kAudioDeviceTransportTypeBuiltIn ? 0 : 1, $1.localizedName)
            }
    }
    func start(microphone: Bool, microphoneID: String? = nil,
               completion: @escaping (Result<String, Error>) -> Void) {
        queue.async { [self] in
            do {
                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
                        ?? AVCaptureDevice.default(for: .video) else {
                    throw SentryError("找不到摄像头。请打开 Mac 屏幕或连接摄像头后重试。")
                }
                let input = try AVCaptureDeviceInput(device: device)
                session.beginConfiguration()
                do {
                    guard session.canAddInput(input) else { throw SentryError("无法连接摄像头。请检查设备是否可用。") }
                    session.addInput(input)
                    let output = AVCaptureVideoDataOutput()
                    output.alwaysDiscardsLateVideoFrames = true
                    output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
                    guard session.canAddOutput(output) else { throw SentryError("摄像头无法提供视频流。") }
                    session.addOutput(output)
                    output.setSampleBufferDelegate(self, queue: queue)
                    microphoneName = ""
                    if microphone { try configureAudio(deviceID: microphoneID) }
                    try configureVideo(device)
                    session.commitConfiguration()
                } catch {
                    session.commitConfiguration()
                    throw error
                }
                self.microphone = microphone
                lastCompactFrame = -.infinity
                for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
                    observers.append(NotificationCenter.default.addObserver(forName: name, object: session, queue: nil) {
                        [weak self] note in
                        let message = (note.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.localizedDescription
                            ?? "摄像头采集被系统中断。请检查设备后重新开启。"
                        self?.queue.async { [weak self] in
                            if let self, self.active { self.onFailure(message) }
                        }
                    })
                }
                session.startRunning()
                guard session.isRunning else { throw SentryError("摄像头启动失败，请检查系统隐私设置。") }
                active = true
                completion(.success(device.localizedName))
            } catch {
                tearDown()
                completion(.failure(error))
            }
        }
    }
    private func configureVideo(_ device: AVCaptureDevice) throws {
        // Explicit format and durations prevent a preset from selecting 1080p at a lower rate.
        let formats = device.formats.filter { format in
            format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }
        }
        let selected = formats.min { a, b in
            func score(_ format: AVCaptureDevice.Format) -> Int {
                let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                return abs(Int(d.width) - 1280) + abs(Int(d.height) - 720)
            }
            return score(a) < score(b)
        }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if let selected {
            device.activeFormat = selected
            device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
            device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
        } else if session.canSetSessionPreset(.hd1280x720) {
            session.sessionPreset = .hd1280x720
        }
    }
    private func configureAudio(deviceID: String?) throws {
        let available = Self.microphones()
        let selected = deviceID.flatMap { id in available.first(where: { $0.uniqueID == id }) } ?? (deviceID == nil ? available.first : nil)
        guard let mic = selected else { throw SentryError("所选麦克风不可用。请重新选择，或关闭「收录声音」后只看画面。") }
        microphoneName = mic.localizedName
        let input = try AVCaptureDeviceInput(device: mic)
        guard session.canAddInput(input) else { throw SentryError("无法连接麦克风。") }
        session.addInput(input)
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 24000, AVNumberOfChannelsKey: 1,
                                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
                                AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
        guard session.canAddOutput(output) else { throw SentryError("麦克风无法提供音频流。") }
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
    }
    private func tearDown() {
        active = false
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        if session.isRunning { session.stopRunning() }
        session.beginConfiguration()
        for output in session.outputs { session.removeOutput(output) }
        for input in session.inputs { session.removeInput(input) }
        session.commitConfiguration()
        feed.clear()
    }
    func stop(_ done: @escaping () -> Void) {
        queue.async { [self] in tearDown(); DispatchQueue.main.async(execute: done) }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard active else { return }
        if output is AVCaptureAudioDataOutput {
            guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
            let length = CMBlockBufferGetDataLength(block)
            guard length > 0 else { return }
            var data = Data(count: length)
            let ok = data.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
            }
            if ok == kCMBlockBufferNoErr { feed.addAudio(data) }
            return
        }
        guard let input = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        autoreleasepool {
            let now = ProcessInfo.processInfo.systemUptime
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            let clock = session.synchronizationClock ?? CMClockGetHostTimeClock()
            let sampleAge = CMClockGetTime(clock).seconds - pts.seconds
            let captured = Date().timeIntervalSince1970 - max(0, min(5, sampleAge))
            guard let jpeg = encoder.jpeg(input) else { return }
            var compact: Data?
            if now - lastCompactFrame >= 0.16 {
                compact = encoder.jpeg(input, compact: true)
                lastCompactFrame = now
            }
            let width = CVPixelBufferGetWidth(input), height = CVPixelBufferGetHeight(input)
            let scale = min(1, 1280.0 / Double(width))
            feed.publish(jpeg, compact: compact, width: Int(Double(width) * scale), height: Int(Double(height) * scale),
                         captured: captured, microphone: microphone, microphoneName: microphoneName,
                         encodeMS: (ProcessInfo.processInfo.systemUptime - now) * 1000)
        }
    }
}
