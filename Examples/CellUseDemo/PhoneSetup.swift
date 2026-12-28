import DeviceHubMedia
import SwiftUI
import DeviceHubClient
import DeviceHubCore
import NetworkExtension
import UIKit

struct PhoneSetup: View {
    @Bindable var model: ProbeModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("glide.connectedOnce") private var returning = false
    @State private var stage: Stage = .welcome
    @State private var work: Task<Void,Never>?
    @State private var issue = ""
    @State private var openSettings = false
    @State private var retryPair = false
    @State private var tools = false

    enum Stage {
        case welcome, starting, pair, pairing, choose, finding, ready, failed
        var progress: Int {
            switch self {
            case .welcome, .starting: 1
            case .pair, .pairing: 2
            default: 3
            }
        }
    }

    private var busy: Bool { [.starting,.pairing,.finding].contains(stage) }
    private var title: String {
        switch stage {
        case .welcome: returning ? "重新连接 iPhone" : "设置手机控制"
        case .starting: "正在设置 Skydive"
        case .pair: "配对这台 iPhone"
        case .pairing: model.pairingCode != nil ? "你的配对码" : "正在生成配对码"
        case .choose: "选择这台 iPhone"
        case .finding: "正在检查手机"
        case .ready: "配对完成"
        case .failed: "连接未完成"
        }
    }
    private var detail: String {
        switch stage {
        case .welcome: return returning ? "将使用已保存的配对。请保持手机解锁并连接无线网络。" : "Skydive 通过本机回环获取屏幕并执行触控。请确认你信任连接的电脑。"
        case .starting: return "请确认 iOS 的授权提示。系统可能要求输入锁屏密码。"
        case .pair: return "下一步需要前往系统设置，请先阅读以下说明。"
        case .pairing:
            return model.pairingCode == nil ? "请留在此页面，等待六位数配对码出现。" : "切换到设置前请记住配对码，仅在本机输入。"
        case .choose: return "请只选择你手中的这台 iPhone。"
        case .finding: return "请保持无线网络开启并竖直握持手机，正在检查屏幕和触控。"
        case .ready: return "手机控制已就绪。可返回首页启动语音会话或接收电脑任务。"
        case .failed: return issue
        }
    }
    private var symbol: String {
        switch stage {
        case .welcome, .starting: "lock.shield.fill"
        case .pair, .pairing: "gearshape.fill"
        case .ready: "checkmark"
        case .failed: "arrow.clockwise"
        default: "iphone"
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing:20) {
                if stage != .ready && stage != .failed && !returning {
                    HStack(spacing:6) {
                        ForEach(1...3,id:\.self) { i in
                            Capsule().fill(i <= stage.progress ? Color.blue : Color.blue.opacity(0.14)).frame(height:5)
                        }
                    }.frame(width:116).accessibilityLabel("第 \(stage.progress) 步，共 3 步")
                }
                Image(systemName:symbol).font(.system(size:36,weight:.medium))
                    .foregroundStyle(.white).frame(width:86,height:86)
                    .background(LinearGradient(colors:[.cyan,.blue,.indigo],startPoint:.topLeading,endPoint:.bottomTrailing),in:Circle())
                    .shadow(color:.blue.opacity(0.2),radius:14,y:7).accessibilityHidden(true)
                VStack(spacing:10) {
                    Text(title).font(.title.bold()).tracking(-0.6).accessibilityAddTraits(.isHeader)
                    Text(detail).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }.multilineTextAlignment(.center)
                if busy && !(stage == .pairing && model.pairingCode != nil) { ProgressView().accessibilityLabel(title) }
                instructions
            }.padding(.horizontal,24).padding(.vertical,20).frame(maxWidth:.infinity)
        }
        .background(LinearGradient(colors:[Color(red:0.9,green:0.95,blue:1),.white],startPoint:.top,endPoint:.bottom).ignoresSafeArea())
        .safeAreaInset(edge:.bottom) {
            if !busy && stage != .choose {
                VStack(spacing:12) { buttons }.frame(maxWidth:.infinity)
                    .padding(.horizontal,24).padding(.vertical,12)
            }
        }
        .navigationTitle("手机设置").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement:.cancellationAction) {
                Button(busy || stage == .choose ? "取消" : "关闭") {
                    if busy || stage == .choose { disconnect() }
                    dismiss()
                }
            }
            if !busy && (model.hasSession || !model.devices.isEmpty || model.localConnection.status == .connected) {
                ToolbarItem(placement:.primaryAction) {
                    Menu {
                        if model.hasSession || model.agentRun != nil {
                            Button("其他控制方式",systemImage:"slider.horizontal.3") { tools = true }
                        }
                        if model.hasSession || model.localConnection.status == .connected {
                            Button("断开连接",systemImage:"power",role:.destructive) { disconnect() }
                        }
                        if !model.devices.isEmpty {
                            Button("重新配对",systemImage:"arrow.clockwise") { begin(forcePair:true) }
                        }
                    } label: { Image(systemName:"ellipsis.circle") }.accessibilityLabel("更多选项")
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .onAppear {
            if model.phoneReady { stage = .ready }
            else if model.localConnection.status == .connected && model.initialized && !model.hasSession {
                if model.devices.isEmpty { stage = .pair }
                else if model.devices.count > 1 || (UserDefaults.standard.string(forKey:"glide.lastPhone").map { saved in
                    !model.devices.contains { $0.id.rawValue == saved }
                } ?? false) { stage = .choose }
            }
            else if model.agentRun != nil { tools = true }
        }
        .onChange(of:model.phoneReady) { _, ready in
            if stage == .ready && !ready && !tools { stage = .welcome }
        }
        .sheet(isPresented:$tools,onDismiss:{ stage = model.phoneReady ? .ready : .welcome }) {
            NavigationStack {
                ScrollView { GlidePanel(model:model).padding() }
                    .navigationTitle("其他控制方式").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("完成") { tools = false } }
            }
        }
    }

    @ViewBuilder private var instructions: some View {
        switch stage {
        case .welcome, .starting:
            VStack(spacing:18) {
                item("network","本地网络","轻点「允许」，让 Skydive 发现这台 iPhone。")
                if model.usesEmbeddedRoute {
                    item("shield","内置 VPN","允许 Skydive 创建本机 VPN。此操作可能断开其他 VPN。")
                } else {
                    item("shield","Clash Mi · 外部回环","请保持已配置回环的 Clash Mi 连接。Skydive 通过 10.7.0.1 连接本机，不会切换 VPN。")
                }
            }.card()
        case .pair, .pairing:
            if let code = model.pairingCode, stage == .pairing {
                Text(code).font(.system(size:40,weight:.bold,design:.monospaced))
                    .tracking(4).minimumScaleFactor(0.65).lineLimit(1)
                    .foregroundStyle(.blue).privacySensitive().card()
            }
            VStack(spacing:18) {
                item("1.circle.fill","打开系统设置","前往「隐私与安全性」→「开发者模式」。")
                item("2.circle.fill","轻点「与 Skydive 配对」","按系统提示输入锁屏密码。")
                item("3.circle.fill","输入六位数配对码","完成后返回 Skydive。若忘记配对码，可切回来查看。")
            }.card()
            if stage == .pairing && model.pairingCode != nil {
                Button("重新生成配对码") {
                    work?.cancel()
                    stage = .starting
                    work = Task {
                        await model.stop()
                        guard !Task.isCancelled else { return }
                        pair()
                    }
                }.buttonStyle(.bordered)
            }
        case .choose:
            ForEach(model.devices) { device in
                Button(device.name) { work = Task { await find(device) } }.buttonStyle(.bordered)
            }
        case .ready:
            VStack(spacing:16) {
                item("checkmark.circle.fill","屏幕已连接","已能从本机读取屏幕。")
                item("hand.tap.fill","触控已就绪","可随时返回 Skydive 停止会话。")
            }.card()
        default: EmptyView()
        }
    }

    private func item(_ icon:String,_ name:String,_ body:String) -> some View {
        HStack(alignment:.top,spacing:12) {
            Image(systemName:icon).font(.title3).foregroundStyle(.blue).frame(width:26)
            VStack(alignment:.leading,spacing:4) {
                Text(name).font(.headline)
                Text(body).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    @ViewBuilder private var buttons: some View {
        switch stage {
        case .welcome: primary(returning ? "重新连接" : "继续") { begin() }
        case .pair: primary("开始配对") { pair() }
        case .ready: primary("完成") { dismiss() }
        case .failed:
            if openSettings { Button("打开 Skydive 设置") { UIApplication.shared.open(URL(string:UIApplication.openSettingsURLString)!) } }
            primary(retryPair ? "重新配对" : "重试") { begin(forcePair:retryPair) }
        default: EmptyView()
        }
    }

    private func primary(_ text:String, action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Text(text).font(.headline).frame(maxWidth:.infinity,minHeight:56)
                .foregroundStyle(.white).background(Color(red:0.14,green:0.35,blue:0.88),in:RoundedRectangle(cornerRadius:20))
        }.disabled(model.closing)
    }

    private func disconnect() {
        work?.cancel()
        if model.usesEmbeddedRoute { model.localConnection.disconnect() }
        stage = .welcome
        work = Task { await model.stop() }
    }

    private func begin(forcePair:Bool = false) {
        stage = .starting
        openSettings = false
        retryPair = false
        work = Task {
            if model.hasSession || model.agentRun != nil || model.initialized { await model.stop() }
            guard !Task.isCancelled else { return }
            do { try await model.preparePhoneRoute() }
            catch {
                if !Task.isCancelled { fail(model.routeFailureMessage(error)) }
                return
            }
            guard !Task.isCancelled else { return }
            await model.prepare()
            guard !Task.isCancelled else { return }
            guard model.initialized else { fail("请打开无线网络，并允许 Skydive 访问本地网络。",settings:true); return }
            model.startDiscovery()
            if forcePair || model.devices.isEmpty { stage = .pair }
            else if model.devices.count == 1 { await find(model.devices[0]) }
            else { stage = .choose }
        }
    }

    private func pair() {
        stage = .pairing
        guard model.canStart else { fail("请稍等片刻再试。",pair:true); return }
        model.startPairing()
        work = Task {
            let start = Date()
            while model.pairing {
                let limit: TimeInterval = model.pairingCode == nil ? 20 : 120
                if Date().timeIntervalSince(start) > limit && !model.pairedNow {
                    await model.stop()
                    guard !Task.isCancelled else { return }
                    fail("配对超时，请检查无线网络并重新获取配对码。",pair:true)
                    return
                }
                do { try await Task.sleep(for:.milliseconds(250)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            guard model.pairedNow, let selected = model.justPairedDevice else {
                explain("请重新开始配对，在开发者模式中选择 Skydive 并及时输入新配对码。",pair:true)
                return
            }
            await find(selected)
        }
    }

    private func find(_ selected: DeviceSummary) async {
        stage = .finding
        while model.backgrounded {
            do { try await Task.sleep(for:.milliseconds(200)) } catch { return }
        }
        do {
            try await model.waitForPhone(selected)
            returning = true
            stage = .ready
            return
        } catch {
            guard !Task.isCancelled else { return }
        }
        if model.hasSession || model.connecting { await model.stop() }
        guard !Task.isCancelled else { return }
        explain(model.routeFailureMessage(GlideReconnectError.unavailable),settings:model.usesEmbeddedRoute)
    }

    private func fail(_ text:String,settings:Bool = false,pair:Bool = false) {
        issue = text; openSettings = settings; retryPair = pair; stage = .failed
    }

    private func explain(_ fallback:String,settings:Bool = false,pair:Bool = false) {
        switch model.lastFailure {
        case .localNetworkDenied: fail("请为 Skydive 开启本地网络权限，然后返回重试。",settings:true)
        case .developerModeDisabled: fail("请前往设置 → 隐私与安全性 → 开发者模式，开启后按提示重启。")
        case .deviceLocked: fail("请解锁这台 iPhone 后重试。")
        case .deviceBusy: fail("请结束其他手机控制会话后重试。")
        case .developerImageUnavailable,.developerImageIncompatible:
            fail("开发者服务尚未就绪，请将手机连接电脑，准备匹配的开发者镜像后重试。")
        case .needsPairing,.pairingTimedOut,.pairingRejected,.incorrectPairingCode,.corruptPairingRecord,.peerAuthenticationFailed:
            fail("请重新配对，在开发者模式中选择 Skydive，输入最新配对码。",pair:true)
        case .decoderFailed,.mediaStalled: fail("请解锁手机并竖直握持后重试。")
        default: fail(fallback,settings:settings,pair:pair)
        }
    }
}

private extension View {
    func card() -> some View {
        padding(20).frame(maxWidth:.infinity).background(.white,in:RoundedRectangle(cornerRadius:24))
            .shadow(color:.blue.opacity(0.07),radius:16,y:6)
    }
}
