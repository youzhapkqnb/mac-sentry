import Foundation
import AVFoundation
import CoreImage
import ImageIO

struct SentryError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// Encode directly from the camera buffer. No compositing, detection or disk writes.
final class FrameEncoder {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let color = CGColorSpaceCreateDeviceRGB()

    func jpeg(_ buffer: CVPixelBuffer, compact: Bool = false) -> Data? {
        var image = CIImage(cvPixelBuffer: buffer)
        let scale = min(1, (compact ? 480.0 : 1280.0) / image.extent.width)
        if scale < 1 { image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) }
        return context.jpegRepresentation(of: image, colorSpace: color, options: [
            CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): compact ? 0.40 : 0.60
        ])
    }
}

struct LiveStatus: Encodable {
    var microphone = false
    var microphoneName = ""
    var frameTime: Double = 0
    var width = 0
    var height = 0
    var fps: Double = 0
    var encodeMS: Double = 0
    var streamConnected: Bool?
}

struct LiveFrame {
    let sequence: Int
    let captured: Double
    let data: Data
}

final class LiveFeed {
    private let lock = NSLock()
    private var latest: LiveFrame?
    private var compactFrame: LiveFrame?
    private var state = LiveStatus()
    private var frameSequence = 0
    private var frameTimes: [Double] = []
    private var audioChunks: [(sequence: Int, time: Double, data: Data)] = []
    private var audioSequence = 0

    func publish(_ data: Data, compact: Data?, width: Int, height: Int, captured: Double,
                 microphone: Bool, microphoneName: String, encodeMS: Double) {
        lock.withLock {
            frameSequence += 1
            latest = LiveFrame(sequence: frameSequence, captured: captured, data: data)
            if let compact { compactFrame = LiveFrame(sequence: frameSequence, captured: captured, data: compact) }
            let now = ProcessInfo.processInfo.systemUptime
            frameTimes.append(now)
            frameTimes.removeAll { $0 < now - 2 }
            let interval = now - (frameTimes.first ?? now)
            let fps = interval > 0.1 ? Double(frameTimes.count - 1) / interval : 0
            state = LiveStatus(microphone: microphone, microphoneName: microphoneName, frameTime: captured,
                               width: width, height: height, fps: fps, encodeMS: encodeMS)
        }
    }
    func frame(compact: Bool = false) -> LiveFrame? {
        lock.withLock { compact ? compactFrame : latest }
    }
    func status() -> LiveStatus { lock.withLock { state } }
    func clear() {
        lock.withLock {
            latest = nil; compactFrame = nil; state = LiveStatus()
            frameTimes.removeAll(); audioChunks.removeAll()
        }
    }
    func addAudio(_ data: Data) {
        lock.withLock {
            audioSequence += 1
            let now = ProcessInfo.processInfo.systemUptime
            audioChunks.append((audioSequence, now, data))
            audioChunks.removeAll { $0.time < now - 0.25 }
        }
    }
    func audio(after: Int?) -> (Int, Data) {
        lock.withLock {
            var data = Data()
            let now = ProcessInfo.processInfo.systemUptime
            for chunk in audioChunks where chunk.sequence > (after ?? audioSequence - 1) && chunk.time > now - 0.25 {
                data.append(chunk.data)
            }
            return (audioSequence, data)
        }
    }
}
