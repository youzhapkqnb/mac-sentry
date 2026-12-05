import Foundation
import Network
import Darwin

struct LANAddress: Hashable {
    let name: String
    let ip: String
    static func available() -> [LANAddress] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return [] }
        defer { freeifaddrs(first) }
        var result: [LANAddress] = []
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let info = entry.pointee
            guard let addr = info.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  info.ifa_flags & UInt32(IFF_UP) != 0, info.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            var ip = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &ip, socklen_t(ip.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let string = String(cString: ip)
            let parts = string.split(separator: ".").compactMap { Int($0) }
            guard parts.count == 4, parts[0] == 10 || (parts[0] == 192 && parts[1] == 168)
                    || (parts[0] == 172 && (16...31).contains(parts[1])) || (parts[0] == 100 && (64...127).contains(parts[1]))
                    || (parts[0] == 169 && parts[1] == 254) else { continue }
            result.append(LANAddress(name: String(cString: info.ifa_name), ip: string))
        }
        return result.sorted { ($0.name.hasPrefix("en") ? 0 : 1, $0.name, $0.ip) < ($1.name.hasPrefix("en") ? 0 : 1, $1.name, $1.ip) }
    }
}

private final class StreamClient {
    let connection: NWConnection
    let compact: Bool
    let id: String
    var sequence = -1
    var sending = true
    var sendStarted = ProcessInfo.processInfo.systemUptime
    init(_ connection: NWConnection, compact: Bool, id: String) {
        self.connection = connection; self.compact = compact; self.id = id
    }
}

final class LocalServer {
    private let queue = DispatchQueue(label: "cn.local.macsentry.http", qos: .userInitiated)
    private let listener: NWListener
    private let feed: LiveFeed
    private let page: Data
    let ip: String
    let pairing = UUID().uuidString + UUID().uuidString
    private let access = UUID().uuidString + UUID().uuidString
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var streams: [ObjectIdentifier: StreamClient] = [:]
    private var streamTimer: DispatchSourceTimer?
    private var stopped = false
    var onReady: (String) -> Void = { _ in }
    var onError: (String) -> Void = { _ in }
    init(ip: String, feed: LiveFeed, page: Data) throws {
        self.ip = ip; self.feed = feed; self.page = page
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(ip), port: .any)
        listener = try NWListener(using: parameters)
    }
    func start() {
        listener.stateUpdateHandler = { [weak self] state in
            guard let self, !self.stopped else { return }
            switch state {
            case .ready:
                if let port = self.listener.port {
                    self.onReady("http://" + self.ip + ":" + String(port.rawValue) + "/#" + self.pairing)
                }
            case .waiting(let error), .failed(let error): self.onError(error.localizedDescription)
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] c in
            guard let self, !self.stopped, self.connections.count < 48 else { c.cancel(); return }
            let key = ObjectIdentifier(c)
            self.connections[key] = c
            c.stateUpdateHandler = { [weak self, weak c] state in
                switch state {
                case .failed, .cancelled:
                    self?.connections[key] = nil; self?.streams[key] = nil
                    if case .failed = state { c?.cancel() }
                default: break
                }
            }
            c.start(queue: self.queue)
            // Bound incomplete HTTP requests; an active video stream has no fixed expiry.
            self.queue.asyncAfter(deadline: .now() + 10) { [weak self, weak c] in
                if self?.streams[key] == nil { c?.cancel() }
            }
            self.read(c, prefix: Data())
        }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(8), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in self?.sendFrames() }
        streamTimer = timer
        timer.resume()
        listener.start(queue: queue)
    }
    func stop() {
        queue.sync {
            stopped = true
            streamTimer?.cancel(); streamTimer = nil
            listener.cancel()
            for c in connections.values { c.cancel() }
            connections.removeAll(); streams.removeAll()
        }
    }
    private func read(_ c: NWConnection, prefix: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] fragment, _, eof, error in
            guard let self, !self.stopped, error == nil, let fragment, !fragment.isEmpty else { c.cancel(); return }
            var bytes = prefix; bytes.append(fragment)
            guard bytes.count <= 16384 else { self.send(c, 431); return }
            if let cut = bytes.range(of: Data("\r\n\r\n".utf8)),
               let head = String(data: bytes[..<cut.lowerBound], encoding: .utf8) {
                self.handle(c, head: head)
            } else if eof { c.cancel() } else { self.read(c, prefix: bytes) }
        }
    }
    private func handle(_ c: NWConnection, head: String) {
        let lines = head.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count == 3, first[1].hasPrefix("/"), let url = URLComponents(string: String(first[1])) else { send(c, 400); return }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let i = line.firstIndex(of: ":") else { send(c, 400); return }
            let name = line[..<i].lowercased()
            guard headers[name] == nil else { send(c, 400); return }
            headers[name] = line[line.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        guard let port = listener.port, headers["host"] == ip + ":" + String(port.rawValue) else { send(c, 403); return }
        let method = String(first[0])
        if url.path == "/pair", method == "POST" {
            guard headers["x-pair-key"] == pairing else { send(c, 403); return }
            send(c, 204, extra: ["Set-Cookie": "sentry=" + access + "; HttpOnly; SameSite=Strict; Path=/"])
            return
        }
        if url.path == "/unpair", method == "POST" {
            // A logout removes this browser's cookie without disconnecting other paired devices.
            guard headers["x-sentry-action"] == "disconnect" else { send(c, 403); return }
            send(c, 204, extra: ["Set-Cookie": "sentry=; HttpOnly; SameSite=Strict; Path=/; Max-Age=0"])
            return
        }
        guard method == "GET" || method == "HEAD" else { send(c, 405); return }
        let headOnly = method == "HEAD"
        if url.path == "/" { send(c, 200, type: "text/html; charset=utf-8", data: page, headOnly: headOnly); return }
        let cookies = (headers["cookie"] ?? "").split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        guard cookies.contains("sentry=" + access) else { send(c, 401); return }
        switch url.path {
        case "/status":
            var state = feed.status()
            if let id = url.queryItems?.first(where: { $0.name == "stream" })?.value {
                state.streamConnected = streams.values.contains { $0.id == id }
            }
            json(c, state, headOnly)
        case "/stream":
            let compact = url.queryItems?.contains(where: { $0.name == "quality" && $0.value == "low" }) == true
            if headOnly { send(c, 200, type: "multipart/x-mixed-replace; boundary=sentry-frame", headOnly: true) }
            else {
                let id = url.queryItems?.first(where: { $0.name == "session" })?.value ?? ""
                openStream(c, compact: compact, id: id)
            }
        case "/frame":
            let compact = url.queryItems?.contains(where: { $0.name == "quality" && $0.value == "low" }) == true
            if let jpeg = feed.frame(compact: compact) { send(c, 200, type: "image/jpeg", data: jpeg.data, headOnly: headOnly) }
            else { send(c, 204) }
        case "/audio":
            let after = url.queryItems?.first(where: { $0.name == "after" })?.value.flatMap { Int($0) }
            let (serial, pcm) = feed.audio(after: after)
            send(c, 200, type: "application/octet-stream", data: pcm, extra: ["X-Audio-Sequence": String(serial)], headOnly: headOnly)
        default: send(c, 404)
        }
    }
    private func json<T: Encodable>(_ c: NWConnection, _ object: T, _ headOnly: Bool) {
        guard let data = try? JSONEncoder().encode(object) else { send(c, 500); return }
        send(c, 200, type: "application/json", data: data, headOnly: headOnly)
    }
    private func header(_ code: Int, _ length: Int?, _ type: String, _ extra: [String: String]) -> Data {
        let reasons = [200:"OK", 204:"No Content", 400:"Bad Request", 401:"Unauthorized",
                       403:"Forbidden", 404:"Not Found", 405:"Method Not Allowed",
                       431:"Request Header Fields Too Large", 500:"Internal Server Error", 503:"Service Unavailable"]
        var lines = ["HTTP/1.1 \(code) \(reasons[code] ?? "")", "Content-Type: " + type,
                     "Connection: close", "Cache-Control: no-store", "Referrer-Policy: no-referrer", "X-Content-Type-Options: nosniff",
                     "Content-Security-Policy: default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src 'self' blob:; connect-src 'self'; media-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"]
        lines += extra.map { $0.key + ": " + $0.value }
        if let length { lines.append("Content-Length: \(length)") }
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }
    private func send(_ c: NWConnection, _ code: Int, type: String = "text/plain", data: Data = Data(),
                      extra: [String: String] = [:], headOnly: Bool = false) {
        var bytes = header(code, data.count, type, extra)
        if !headOnly { bytes.append(data) }
        c.send(content: bytes, completion: .contentProcessed { _ in c.cancel() })
    }
    private func openStream(_ c: NWConnection, compact: Bool, id: String) {
        guard streams.count < 8 else { send(c, 503); return }
        let client = StreamClient(c, compact: compact, id: id)
        streams[ObjectIdentifier(c)] = client
        c.send(content: header(200, nil, "multipart/x-mixed-replace; boundary=sentry-frame", [:]),
               completion: .contentProcessed { [weak client] error in
            guard error == nil else { c.cancel(); return }
            client?.sending = false
        })
        // Observe browser cancellation even when the feed is momentarily idle.
        c.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in c.cancel() }
    }
    private func sendFrames() {
        guard !stopped, !streams.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        for client in streams.values {
            if client.sending {
                // A slow connection must not build a growing queue of old camera frames.
                if now - client.sendStarted > 1 { client.connection.cancel() }
                continue
            }
            guard let frame = feed.frame(compact: client.compact), frame.sequence != client.sequence,
                  Date().timeIntervalSince1970 - frame.captured < 2 else { continue }
            client.sequence = frame.sequence
            client.sending = true
            client.sendStarted = now
            var part = Data(("--sentry-frame\r\nContent-Type: image/jpeg\r\nContent-Length: \(frame.data.count)\r\n"
                             + "X-Sequence: \(frame.sequence)\r\nX-Captured-At: \(frame.captured)\r\n\r\n").utf8)
            part.append(frame.data); part.append(Data("\r\n".utf8))
            client.connection.send(content: part, completion: .contentProcessed { [weak client] error in
                guard let client else { return }
                if error != nil { client.connection.cancel() }
                client.sending = false
            })
        }
    }
}
