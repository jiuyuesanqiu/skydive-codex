import SwiftUI
import CryptoKit
import CellUse
import CellUseRuntime
import DeviceHubClient
import DeviceHubCore
import DeviceHubMedia

private struct MacConfig: Decodable, Sendable {
    let pin, token, host: String
    static let local = Bundle.main.url(forResource: "CodexLocal", withExtension: "plist")
        .flatMap { try? Data(contentsOf: $0) }
        .flatMap { try? PropertyListDecoder().decode(Self.self, from: $0) }
}

// Only the certificate provisioned by this build's Mac is accepted.
private final class MacTrust: NSObject, URLSessionDelegate {
    let pin: String
    init(_ pin: String) { self.pin = pin }
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
              SHA256.hash(data: SecCertificateCopyData(leaf) as Data).map({ String(format: "%02x", $0) }).joined() == pin
        else { completionHandler(.cancelAuthenticationChallenge, nil); return }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

private struct Request: Decodable {
    let op: String
    let x, y, endX, endY, duration: Double?
    let text: String?
    let expires: Double
}

@MainActor @Observable final class MacControl {
    var active = false
    var status = ""
    private weak var phone: ProbeModel?
    private var socket: URLSessionWebSocketTask?
    private var job: Task<Void,Never>?
    private var monitor: Task<Void,Never>?
    func stop(_ reason: String = "控制已停止") {
        guard active else { return }
        active = false
        status = reason
        let code = reason == "手机已锁定" ? "locked" : reason == "系统已结束后台控制" ? "background-ended" : "stopped"
        socket?.cancel(with: .goingAway, reason: Data(code.utf8))
        socket = nil
        monitor?.cancel()
        job?.cancel()
        ContinuedWork.shared.finish(success: true)
        if let model = phone, let id = model.session?.id {
            Task {
                guard !active, model.session?.id == id, !model.closing else { return }
                await model.stop()
            }
        }
        phone = nil
    }

    // A public URL scheme alone is not authority to start remote control.
    func openSignedLaunch(_ url: URL, _ model: ProbeModel) {
        guard url.scheme == "skydive-codex", url.host == "start",
              let config = MacConfig.local else { return }
        let parts = url.pathComponents
        guard parts.count == 5, let time = Double(parts[2]),
              abs(Date().timeIntervalSince1970 - time) < 45,
              IPv4Address(parts[1]) != nil, parts[3].count == 32, parts[4].count == 64 else { return }
        let message = Data(parts[1...3].joined(separator: "/").utf8)
        var tag = Data()
        for i in stride(from: 0, to: 64, by: 2) {
            guard let byte = UInt8(parts[4].dropFirst(i).prefix(2), radix: 16) else { return }
            tag.append(byte)
        }
        guard HMAC<SHA256>.isValidAuthenticationCode(tag, authenticating: message,
                    using: SymmetricKey(data: Data(config.token.utf8))) else { return }
        let store = UserDefaults.standard
        let key = "codex.usedLaunchTokens"
        var used = store.dictionary(forKey: key) as? [String:Double] ?? [:]
        used = used.filter { $0.value + 45 > Date().timeIntervalSince1970 }
        guard used[parts[3]] == nil else { return }
        used[parts[3]] = time
        store.set(used, forKey: key)
        if active { stop() }
        store.set(parts[1], forKey: "codex.mac.ip")
        start(parts[1], model)
    }

    private var launchConsumed = false

    // Only a paired development host can supply process environment at launch.
    // Keep its connection settings in memory, separate from the original Mac.
    func developerLaunch(_ model: ProbeModel) {
        guard !launchConsumed, !active else { return }
        launchConsumed = true
        let env = ProcessInfo.processInfo.environment
        guard let host = env["SKYDIVE_HOST"], let pin = env["SKYDIVE_PIN"],
              let token = env["SKYDIVE_SESSION"], let stamp = env["SKYDIVE_AT"].flatMap(Double.init),
              abs(Date().timeIntervalSince1970 - stamp) < 45, pin.count == 64, token.count == 64 else { return }
        connect(host, model, MacConfig(pin: pin, token: token, host: host))
    }

    func start(_ host: String, _ model: ProbeModel) {
        guard let config = MacConfig.local else { return }
        connect(host, model, config)
    }

    private func connect(_ host: String, _ model: ProbeModel, _ config: MacConfig) {
        guard !active else { return }
        guard IPv4Address(host) != nil, let url = URL(string: "wss://\(host):48731/phone") else {
            status = "请输入 Mac 的 IPv4 地址"; return
        }
        active = true
        phone = model
        status = "正在连接手机控制服务…"
        job = Task {
            do {
                try await model.restorePhone()
                try Task.checkCancellation()
            } catch {
                if !Task.isCancelled { stop("手机控制未就绪 · \(error.localizedDescription)") }
                return
            }
            var connectedOnce = false
            var delay = 1
            status = "正在验证电脑…"
            let identity = UUID().uuidString
            while active && !Task.isCancelled {
                let session = URLSession(configuration: .ephemeral, delegate: MacTrust(config.pin), delegateQueue: nil)
                let ws = session.webSocketTask(with: url)
                socket = ws
                ws.maximumMessageSize = 4096
                let timeout = Task {
                    do { try await Task.sleep(for: .seconds(15)) } catch { return }
                    ws.cancel()
                }
                do {
                    defer {
                        timeout.cancel()
                        session.invalidateAndCancel()
                    }
                    ws.resume()
                    try await ws.send(.string(config.token + ":" + identity))
                    guard case .string("ready") = try await ws.receive() else { throw GlideError("Mac rejected") }
                    try Task.checkCancellation()
                    timeout.cancel()
                    delay = 1
                    status = connectedOnce ? "已自动重新连接电脑" : "已连接，可切换到其他 App"
                    if !connectedOnce {
                        connectedOnce = true
                        model.continuedWork.submit(remote: true, start: {}, expire: { self.stop("系统已结束后台控制") })
                        monitor = Task {
                            let initial = model.receivedFrameCount
                            while !Task.isCancelled {
                                model.continuedWork.recordRemoteFrames(model.receivedFrameCount - initial)
                                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                            }
                        }
                    }
                    while !Task.isCancelled {
                        guard case .string(let line) = try await ws.receive() else { throw GlideError("Invalid reply") }
                        let req = try JSONDecoder().decode(Request.self, from: Data(line.utf8))
                        if req.op == "stop" {
                            defer { if !Task.isCancelled { stop() } }
                            try await ws.send(.string(#"{"stopped":true}"#))
                            return
                        }
                        let result: [String: Any]
                        do { result = try await perform(req, model) }
                        catch { result = ["error": String(describing: error)] }
                        try await ws.send(.string(String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self)))
                    }
                } catch {
                    guard !Task.isCancelled, active else { return }
                    if ws.closeCode == .policyViolation || !connectedOnce {
                        stop("连接未通过 · 请检查电脑地址和服务状态")
                        return
                    }
                    status = "网络中断，正在自动重连 · \((error as NSError).code)"
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    delay = min(8, delay * 2)
                }
            }
        }
    }

    private func perform(_ r: Request, _ m: ProbeModel) async throws -> [String: Any] {
        try Task.checkCancellation()
        guard active, Date().timeIntervalSince1970 < r.expires else { throw GlideError("Expired") }
        if r.op == "health" {
            let age = m.latestFrame.map { -$0.metadata.receivedAt.timeIntervalSinceNow } ?? .infinity
            return ["ready": m.session != nil && m.inputReady && (0...2).contains(age),
                    "background": m.backgrounded, "work": m.continuedWork.snapshot.status]
        }
        guard let device = m.session, let f = m.latestFrame, f.metadata.orientation == .portrait,
              (0...1.5).contains(-f.metadata.receivedAt.timeIntervalSinceNow) else { throw GlideError("Need fresh portrait frame") }
        let w = f.image.width, h = f.image.height
        if r.op == "screen" {
            guard let data = UIImage(cgImage: f.image).jpegData(compressionQuality: 0.76) else { throw GlideError("JPEG failed") }
            return ["jpeg": data.base64EncodedString(), "width": w, "height": h, "background": m.backgrounded]
        }
        guard m.inputReady else { throw GlideError("Input unavailable") }
        if r.op == "home" { try await device.command(.buttonTap(.home)); return ["sent": true] }
        guard m.backgrounded else { throw GlideError("Use home or leave Skydive before input") }
        let action: PhoneAction
        switch r.op {
        case "tap": action = .tap(x: r.x ?? -1, y: r.y ?? -1)
        case "swipe": action = .swipe(fromX: r.x ?? -1, fromY: r.y ?? -1, toX: r.endX ?? -1, toY: r.endY ?? -1, duration: r.duration ?? 0.35)
        case "type": action = .typeText(r.text ?? "")
        default: throw GlideError("Unknown action")
        }
        try await PhoneInputDelivery.deliver(action, contextIsValid: {
            self.active && m.backgrounded && m.inputReady && m.session?.id == device.id &&
            m.latestFrame?.metadata.orientation == .portrait && m.latestFrame?.image.width == w && m.latestFrame?.image.height == h
        }, send: { event in
            try await device.command(CellUseRuntime.nativeCommand(event, width: w, height: h))
        })
        return ["sent": true]
    }
}

import Network
struct MacPanel: View {
    let control: MacControl
    let model: ProbeModel
    @State private var confirm = false
    @AppStorage("codex.mac.ip") private var host = MacConfig.local?.host ?? ""
    var body: some View {
        if MacConfig.local != nil || control.active {
            VStack(spacing: 6) {
                Button {
                    if control.active { control.stop() } else { confirm = true }
                } label: {
                    Label(control.active ? "停止电脑控制" : "连接 Codex", systemImage: control.active ? "stop.circle.fill" : "desktopcomputer")
                }.buttonStyle(.bordered).tint(control.active ? Color.red : Color.blue)
                if !control.status.isEmpty { Text(control.status).font(.caption).multilineTextAlignment(.center) }
            }.padding(.top, 10)
            .alert("允许这台 Mac 控制 iPhone？", isPresented: $confirm) {
                TextField("Mac IPv4", text: $host).keyboardType(.numbersAndPunctuation)
                Button("允许连接") { control.start(host, model) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("Codex 可按需读取屏幕、点击、滑动和输入。截图可能发送给模型。连接不限时，空闲时保持连接。返回此处可随时停止。")
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in control.stop("手机已锁定") }
        }
    }
}
