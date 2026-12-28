import SwiftUI
import SafariServices
import UniformTypeIdentifiers

private struct ApprovalPage: Identifiable {
    let url: URL
    let id = UUID()
}

private struct ApprovalBrowser: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url:url)
    }
    func updateUIViewController(_ controller:SFSafariViewController,context:Context) {}
}

struct GlideHome: View {
    @State private var remote = MacControl()
    @State private var model = ProbeModel()
    @State private var account = GlideAccount()
    @State private var live = GlideLive()
    @AppStorage("glide.connectedOnce") private var returning = false
    @State private var reconnect: Task<Void,Never>?
    private var canStart: Bool { returning || model.phoneReady }
    @State private var login: Task<Void,Never>?
    @State private var settings = false
    @State private var setup = false
    @State private var authorize = false
    @State private var page: ApprovalPage?
    @State private var usingCode = false
    @State private var copied = false
    @AppStorage("skydive.shareConsent.v2") private var shareConsent = false
    @State private var share = false
    @State private var problem = ""
    @State private var showReply = false
    @State private var inbox = ReplyInbox.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric private var orbSize = 164.0
    private let ink = Color(red:0.09,green:0.16,blue:0.26)
    private let blue = Color(red:0.14,green:0.35,blue:0.88)
    private var title: String {
        if live.computerActive, let job = live.computerTask { return job.phase.title }
        if remote.active && !live.active { return "电脑已连接" }
        if reconnect != nil { return "正在准备…" }
        if live.connected {
            if let issue = live.issue { return issue.title }
            if live.paused { return "已暂停" }
            if live.quietInput { return "未检测到声音" }
            if let note = live.note {
                switch note.kind {
                case .reply: return "回复"
                case .done: return "完成"
                case .help: return "需要协助"
                case .progress: return "执行中"
                }
            }
            return live.audioReady ? "正在聆听" : "正在连接…"
        }
        if live.active { return "正在连接…" }
        if account.busy { return account.code.isEmpty ? "正在连接…" : "在 OpenAI 页面授权" }
        if !account.signedIn { return "用语音控制 iPhone" }
        return canStart ? "准备就绪" : "连接这台 iPhone"
    }
    private var subtitle: String {
        if let job = live.computerTask, remote.active {
            if let issue = live.issue { return issue.hint }
            return job.detail.isEmpty ? job.phase.title : job.detail
        }
        if remote.active { return account.signedIn ? "在电脑上发送任务，手机会自动执行。" : "请先停止电脑控制，再登录 ChatGPT。" }
        if reconnect != nil { return "连接期间请保持手机竖屏并解锁。" }
        if let issue = live.issue { return issue.hint }
        if live.active { return live.quietInput || live.paused ? live.message : live.note?.text ?? live.message }
        if account.busy {
            if account.code.isEmpty { return "请在 OpenAI 页面完成登录。" }
            return copied ? "在 OpenAI 页面粘贴验证码并授权，再点「完成」返回。" : "复制验证码并打开 OpenAI 授权页面。"
        }
        if !account.signedIn { return "登录后可用语音操作应用，也可接收电脑发来的 AI 任务。" }
        return canStart ? "语音会话会将屏幕和麦克风音频共享给 OpenAI。" : "先配对这台手机，启用屏幕捕获和触控。"
    }
    private var actionTitle: String {
        if reconnect != nil { return "取消" }
        if live.active { return "停止会话" }
        if account.busy { return "取消登录" }
        if !account.signedIn { return "登录 ChatGPT" }
        return canStart ? "开始语音会话" : "设置手机控制"
    }

    private func handleShortcut() {
        guard !remote.active, phase == .active, SkydiveLaunch.shared.consume() else { return }
        guard !live.active, reconnect == nil, !account.busy, !setup, !authorize,
              !share, !inbox.presented, page == nil else { return }
        if settings {
            settings = false
            problem = "设置已关闭。准备好后请点「开始语音会话」。"
            return
        }
        account.restoreIfNeeded()
        beginSharing()
    }

    private func beginSharing() {
        if !account.signedIn { usingCode = false; authorize = true }
        else if !canStart { setup = true }
        else if shareConsent { startSession() }
        else { share = true }
    }

    private func startSession() {
        guard !remote.active, reconnect == nil, !live.active, account.signedIn else { return }
        problem = ""
        let tap = ProcessInfo.processInfo.systemUptime
        reconnect = Task { @MainActor in
            defer { reconnect = nil }
            do {
                guard !Task.isCancelled else { return }
                let meter = Task { await account.usage() }
                do { try await model.restorePhone() }
                catch { meter.cancel(); throw error }
                guard !Task.isCancelled, phase == .active, !model.backgrounded, account.signedIn else {
                    meter.cancel()
                    if !model.closing { await model.stop() }
                    return
                }
                live.start(model,account,meter:meter,tappedAt:tap)
            } catch {
                guard !Task.isCancelled else { return }
                if let failure = error as? PhoneRouteFailure {
                    problem = failure.localizedDescription
                    return
                }
                switch error as? GlideReconnectError {
                case .pairing, .choose: setup = true
                case .tunnel: problem = "无法启动内置 VPN，请检查系统授权。"
                case .network: problem = "请检查无线网络和 Skydive 的本地网络权限。"
                case .portrait: problem = "请将 iPhone 竖直握持，然后重新开始。"
                case .busy: problem = "手机控制正忙，请稍后再试。"
                default:
                    switch model.lastFailure {
                    case .needsPairing, .corruptPairingRecord, .peerAuthenticationFailed:
                        problem = "无法验证配对，请前往设置中的「手机控制」重新配对。"
                    case .developerModeDisabled: problem = "请在设置的「隐私与安全性」中开启开发者模式。"
                    case .deviceLocked: problem = "请解锁这台 iPhone 后重试。"
                    default: problem = "无法连接这台 iPhone。请检查无线网络和本机回环。"
                    }
                }
            }
        }
    }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 690 || textSize >= .xxLarge
            let content = VStack(spacing:0) {
                HStack(spacing:7) { Image("SkydiveMark").resizable().frame(width:23,height:23); Text("Skydive") }.font(.title2.bold()).padding(.top,compact ? 16 : 26)
                    .frame(maxWidth:.infinity)
                    .overlay(alignment:.topLeading) {
                        if account.signedIn {
                            Button { inbox.open() } label: {
                                Image(systemName:"bubble.left.and.text.bubble.right").font(.title3).padding(12)
                            }.accessibilityLabel("回复记录").padding(.top,14).disabled(reconnect != nil)
                        }
                    }
                    .overlay(alignment:.topTrailing) {
                        Button { settings = true } label: {
                            Image(systemName:"gearshape").font(.title3).padding(12)
                        }.accessibilityLabel("设置")
                        .padding(.top,14).disabled(remote.active || live.active || account.busy || reconnect != nil)
                    }
                Spacer(minLength:compact ? 12 : 30)
                let d = min(orbSize,geo.size.width*0.46,geo.size.height*(compact ? 0.15 : 0.25))
                SkydiveBloom(size:d,listening:live.streaming,
                             visible:!setup && !settings && page == nil && !share && !authorize)
                    .scaleEffect(reduceMotion ? 1 : (live.streaming ? 1.055 : (live.active || reconnect != nil ? 0.96 : 1)))
                    .animation(reduceMotion ? nil : .spring(duration:0.45,bounce:0.19),value:live.streaming)
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.22),value:live.active || reconnect != nil)
                Text(title).font(.system(size:30,weight:.bold)).tracking(-0.9).padding(.top,compact ? 16 : 40)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.2),value:title)
                Text(verbatim:subtitle)
                    .lineLimit(live.note == nil ? nil : 3)
                    .privacySensitive(live.note != nil)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.2),value:subtitle)
                    .font(.body).lineSpacing(3).foregroundStyle(ink.opacity(0.73))
                    .frame(maxWidth:320).fixedSize(horizontal:false,vertical:true).padding(.top,12)
                if live.note != nil && !live.quietInput {
                    Button("查看完整回复") {
                        if let saved = inbox.items.first, saved.note == live.note { inbox.open(saved.id) }
                        else { showReply = true }
                    }
                        .font(.subheadline.weight(.medium)).padding(.top,8)
                }
                if !account.code.isEmpty {
                    Text(account.code).font(.title2.monospaced().bold()).privacySensitive().padding(.vertical,14)
                    Button {
                        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier:account.code]],
                            options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(120)])
                        copied = true
                        page = ApprovalPage(url:URL(string:"https://auth.openai.com/codex/device")!)
                    } label: {
                        Label("复制验证码并打开 OpenAI",systemImage:"doc.on.doc")
                    }.buttonStyle(.borderedProminent)
                } else if account.busy {
                    ProgressView().padding(.top,16)
                }
                if live.connected && !live.computerActive {
                    Button {
                        if live.paused { live.resumeFromButton(model) } else { live.pause() }
                    } label: {
                        Label(live.needsUnmute ? "取消静音并继续" : live.paused ? "继续" : "暂停",systemImage:live.paused ? "play.fill" : "pause.fill")
                            .font(.subheadline.weight(.semibold)).padding(.horizontal,20).frame(minHeight:46)
                            .background(.white.opacity(0.85),in:Capsule())
                    }.buttonStyle(.plain).padding(.top,22)
                }
                if !live.active && !account.busy && reconnect == nil {
                    if !problem.isEmpty { Text(problem).foregroundStyle(.red).padding(.top,16) }
                    else if !live.message.isEmpty && account.signedIn {
                        Text(live.message).font(.subheadline).foregroundStyle(.secondary).padding(.top,14)
                    }
                }
                if account.signedIn && !live.active && reconnect == nil { ComputerPermission() }
                Spacer(minLength:compact ? 10 : 20)
                if !remote.active || live.active {
                Button {
                    if let reconnect { reconnect.cancel() }
                    else if live.computerActive { live.cancelComputerTask() }
                    else if live.active { live.stop() }
                    else if account.busy { login?.cancel() }
                    else { beginSharing() }
                } label: {
                    HStack(spacing:10) {
                        if live.active { Image(systemName:"stop.fill") }
                        else if reconnect == nil && !account.busy && account.signedIn && canStart {
                            Image(systemName:"waveform").font(.title3.weight(.semibold))
                        }
                        Text(actionTitle).font(.headline)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal,20).padding(.vertical,15)
                    .frame(maxWidth:.infinity,minHeight:60)
                    .background {
                        Capsule().fill(LinearGradient(colors:live.active
                            ? [Color(red:0.85,green:0.17,blue:0.23),Color(red:0.72,green:0.08,blue:0.17)]
                            : [Color(red:0.07,green:0.42,blue:0.92),blue,Color(red:0.18,green:0.23,blue:0.78)],
                            startPoint:.topLeading,endPoint:.bottomTrailing))
                            .overlay(Capsule().strokeBorder(.white.opacity(0.24),lineWidth:1))
                            .shadow(color:(live.active ? Color.red : blue).opacity(0.20),radius:14,y:7)
                    }
                    .contentShape(Capsule())
                }.buttonStyle(.plain).frame(maxWidth:380)
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.24),value:live.active)
                }
                if !live.active && reconnect == nil && !account.busy {
                    MacPanel(control: remote, model: model)
                }
                if !remote.active && !account.busy && !account.signedIn {
                    Button("使用验证码登录") { usingCode = true; authorize = true }
                        .font(.subheadline).padding(.top,16)
                }
                if live.computerActive {
                    Label("文字任务仅共享屏幕，麦克风已关闭",systemImage:"mic.slash")
                        .font(.footnote).padding(.top,12)
                } else if live.streaming {
                    Label("正在向 OpenAI 共享屏幕和麦克风音频",systemImage:"dot.radiowaves.left.and.right")
                        .font(.footnote).foregroundStyle(ink.opacity(0.75)).padding(.top,18)
                } else if !live.active && account.signedIn && canStart && reconnect == nil {
                    Text("可随时暂停或停止").font(.footnote).foregroundStyle(ink.opacity(0.67))
                        .padding(.top,18)
                }
                Color.clear.frame(height:compact ? 12 : 30).accessibilityHidden(true)
            }.padding(.horizontal,24)
            if textSize.isAccessibilitySize || compact {
                ScrollView { content.frame(minHeight:geo.size.height) }
                    .scrollBounceBehavior(.basedOnSize)
            } else {
                content.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
        .multilineTextAlignment(.center).foregroundStyle(ink).tint(blue)
        .background(LinearGradient(colors:[Color(red:0.88,green:0.94,blue:1),Color(red:0.98,green:0.99,blue:1)],startPoint:.top,endPoint:.bottom).ignoresSafeArea())
        .preferredColorScheme(.light)
        .sensoryFeedback(.impact(weight:.light,intensity:0.75),trigger:live.connected) { was, now in !was && now }
        .sensoryFeedback(.impact(weight:.medium,intensity:0.85),trigger:live.connected) { was, now in was && !now }
        .onChange(of:live.note) { _, note in if note == nil { showReply = false } }
        .onChange(of:account.signedIn) { _, signedIn in
            if !signedIn { UserDefaults.standard.removeObject(forKey:"skydive.allowComputerAI"); inbox.presented = false; inbox.clear() }
        }
        .sheet(isPresented:$inbox.presented) { ReplyHistory(live:live,inbox:inbox) }
        .sheet(isPresented:$showReply) {
            NavigationStack {
                ScrollView {
                    Text(verbatim:live.note?.text ?? "").privacySensitive()
                        .frame(maxWidth:.infinity,alignment:.leading).padding()
                }.navigationTitle("Skydive").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("完成") { showReply = false } }
                    .safeAreaInset(edge:.bottom) {
                        Button("停止会话",role:.destructive) { live.stop() }.padding()
                    }
            }.presentationDetents([.medium,.large])
        }
        .sheet(isPresented:$settings) {
            SkydiveSettings(model:model,account:account,diagnostics:live.diagnostics)
                .onDisappear { if !account.signedIn { problem = "" } }
        }
        .sheet(isPresented:$setup) {
            NavigationStack {
                PhoneSetup(model:model)
            }
        }
        .onChange(of:account.browserURL) { _, url in
            page = url.map { ApprovalPage(url:$0) }
        }
        .onChange(of:account.busy) { _, busy in
            if !busy { page = nil }
        }
        .sheet(item:$page,onDismiss:{
            if account.browserURL != nil { login?.cancel() }
        }) { browser in
            ApprovalBrowser(url:browser.url).ignoresSafeArea()
        }
        .alert("登录 ChatGPT？",isPresented:$authorize) {
            Button("继续") {
                problem = ""
                login = Task {
                    copied = false
                    do {
                        if usingCode { try await account.login() }
                        else { try await account.browserLogin() }
                    }
                    catch { if !Task.isCancelled { problem = error.localizedDescription } }
                }
            }
            Button("取消",role:.cancel) {}
        } message: {
            Text("请在 OpenAI 页面完成授权。页面可能显示 Codex。此非官方客户端会在本机钥匙串中保存登录凭据，直至退出登录。登录时不会共享屏幕或开启麦克风。")
        }
        .alert("共享屏幕和麦克风？",isPresented:$share) {
            Button("开始聆听") { shareConsent = true; startSession() }
            Button("取消",role:.cancel) {}
        } message: {
            Text("开始语音会话或运行快捷指令后，屏幕、可见通知和麦克风音频会发送给 OpenAI。返回应用后仍会继续共享，直至你暂停或停止。")
        }
        .task {
            remote.live = live; remote.account = account
            if phase == .active { remote.developerLaunch(model) }
        }
        .onOpenURL { url in
            guard !live.active, reconnect == nil, !account.busy, !model.pairing else { return }
            remote.openSignedLaunch(url, model)
        }
        .onChange(of:SkydiveLaunch.shared.pending,initial:true) { _,_ in handleShortcut() }
        .onChange(of:phase) { _, phase in
            if phase == .background { reconnect?.cancel(); live.background(true) }
            if phase == .active { account.restoreIfNeeded(); live.background(false) }
            model.sceneChanged(isBackground:phase == .background, streamingAudio:(live.streaming && !live.computerActive) || (remote.active && model.continuedWork.running))
            if phase == .active { remote.live = live; remote.account = account; remote.developerLaunch(model); handleShortcut() }
        }
    }
}

private struct SkydiveSettings: View {
    let model: ProbeModel
    let account: GlideAccount
    let diagnostics: GlideDiagnostics
    @Environment(\.dismiss) private var dismiss
    @AppStorage("skydive.shareConsent.v2") private var consent = false
    @AppStorage("launch.disabled") private var launchDisabled = false
    @AppStorage("launch.alarmRoutine") private var alarmRoutine = false
    @AppStorage("skydive.useEmbeddedVPN") private var embedded = UserDefaults.standard.bool(forKey:"skydive.useEmbeddedVPN")
    @State private var checkingPhone = false
    @State private var screenCheck = ""
    @State private var confirmSignOut = false

    private func runPhoneCheck() async {
        defer { checkingPhone = false }
        screenCheck = "正在检查屏幕捕获…"
        do {
            try await model.restorePhone()
            try Task.checkCancellation()
            screenCheck = embedded ? "内置 VPN · 屏幕捕获正常" : "现有 VPN · 本机回环和屏幕捕获正常"
        } catch {
            screenCheck = model.routeFailureMessage(error)
        }
        if !model.closing && (model.hasSession || model.connecting) { await model.stop() }
    }
    @State private var logoutError = false
    @State private var destination: Destination?
    private enum Destination: String, Identifiable {
        case phone, usage
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("控制通道", selection: $embedded) {
                        Text("现有 VPN · Clash Mi").tag(false)
                        Text("Skydive 内置 VPN").tag(true)
                    }
                    .disabled(checkingPhone || model.connecting || model.closing || model.pairing)
                    .onChange(of:embedded) { _, _ in
                        screenCheck = ""
                        if model.hasSession { Task { await model.stop() } }
                    }
                    Text(embedded ? "连接时可能断开其他 VPN。" : "使用已有的 10.7.0.1 回环，不切换 VPN。请先在 Clash Mi 中连接。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Button { destination = .phone } label: {
                        Label("手机控制",systemImage:"iphone")
                    }
                    NavigationLink {
                        Form {
                            Section("设置操作按钮") {
                                Text("1. 打开 iPhone 设置，选择「操作按钮」。")
                                Text("2. 滑到「快捷指令」，轻点「选取快捷指令」。")
                                Text("3. 搜索并选择「启动 Skydive」。")
                            }
                            Section {
                                Text("长按操作按钮打开 Skydive。如有提示，请先解锁手机。")
                                Text("设置完成后，快捷指令可启动共享屏幕和麦克风的语音会话。仍会遵循你的确认设置。")
                            }
                        }.navigationTitle("操作按钮")
                    } label: {
                        Label("操作按钮",systemImage:"button.vertical.left.press")
                    }
                    NavigationLink { MicrophoneCheck() } label: {
                        Label("测试麦克风",systemImage:"mic")
                    }
                    Button { destination = .usage } label: {
                        Label("用量与历史记录",systemImage:"chart.bar")
                    }
                }
                Section {
                    Toggle("直接打开应用",isOn:Binding(get:{ !launchDisabled },set:{ launchDisabled = !$0 }))
                    if !launchDisabled { Toggle("启用我的闹钟快捷指令",isOn:$alarmRoutine) }
                } footer: {
                    if alarmRoutine && !launchDisabled {
                        Text("说「运行我的闹钟快捷指令」即可执行已保存的 Skydive Alarms，每次会话限一次。请仅启用你信任的指令。")
                    } else if !launchDisabled {
                        Text("可直接打开时钟、Spotify 和地图。闹钟自动化需配合名为 Skydive Alarms 的快捷指令。")
                    }
                }
                ReplyPreferences()
                Section {
                    Button { checkingPhone = true } label: {
                        HStack {
                            Label("测试手机控制",systemImage:"checkmark.circle")
                            Spacer()
                            if checkingPhone { ProgressView() }
                        }
                    }
                    if !screenCheck.isEmpty {
                        Label(screenCheck,systemImage:"iphone").font(.subheadline)
                    }
                } footer: {
                    Text("验证实际屏幕和触控连接，不启动 ChatGPT 会话。")
                }
                if account.signedIn {
                    if consent {
                        Section {
                            Button("下次共享前询问") { consent = false }
                        } footer: {
                            Text("语音会话将持续共享屏幕和麦克风音频，直到暂停或停止。")
                        }
                    }
                    Section {
                        Button("退出登录",role:.destructive) { confirmSignOut = true }
                    }
                }
                Section {
                    let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "—"
                    let build = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "—"
                    LabeledContent("Skydive",value:"\(version)（构建版本 \(build)）")
                } footer: {
                    Text("非官方客户端，仅供个人使用。")
                }
            }
            .disabled(checkingPhone)
            .interactiveDismissDisabled(checkingPhone)
            .task(id:checkingPhone) { if checkingPhone { await runPhoneCheck() } }
            .navigationTitle("设置")
            .toolbar { Button("完成") { dismiss() }.disabled(checkingPhone) }
            .sheet(item:$destination) { item in
                switch item {
                case .phone: NavigationStack { PhoneSetup(model:model) }
                case .usage: RunDetails(diagnostics:diagnostics,account:account)
                }
            }
            .confirmationDialog("退出 Skydive 登录？",isPresented:$confirmSignOut,titleVisibility:.visible) {
                Button("退出登录",role:.destructive) {
                    do { try account.logout(); consent = false; dismiss() }
                    catch { logoutError = true }
                }
            }
            .alert("退出登录失败",isPresented:$logoutError) {
                Button("好",role:.cancel) {}
            } message: { Text("请解锁 iPhone 后重试。") }
        }
        .multilineTextAlignment(.leading)
    }
}

private struct RunDetails: View {
    let diagnostics: GlideDiagnostics
    let account: GlideAccount
    @State private var usage: AccountUsage?
    @State private var loading = true
    @State private var measuring = true
    @State private var history: [GlideReport] = []
    @State private var selected = 0
    @State private var confirmDelete = false

    private func label(_ index: Int) -> String {
        let stamp = history[index].startedAt?.formatted(date:.abbreviated,time:.standard) ?? "较早的会话"
        return index == 0 ? "最近一次 · " + stamp : stamp
    }
    @Environment(\.dismiss) private var dismiss
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                if account.signedIn {
                    Section("账号用量") {
                        if let usage {
                            ForEach(usage.windows.indices,id:\.self) { i in
                                let window = usage.windows[i]
                                VStack(alignment:.leading,spacing:5) {
                                    LabeledContent(window.label,value:"剩余 " + window.remaining)
                                    ProgressView(value:100-window.used_percent,total:100)
                                    Text("重置时间 " + Date(timeIntervalSince1970:Double(window.reset_at)).formatted(date:.abbreviated,time:.shortened))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        } else if loading { ProgressView() }
                        else { Text("暂时无法获取账号额度，下拉重试。") }
                    }
                }
                if history.indices.contains(selected) {
                    let run = history[selected]
                    Section("会话历史") {
                        Picker("会话",selection:$selected) {
                            ForEach(history.indices,id:\.self) { i in Text(label(i)).tag(i) }
                        }.pickerStyle(.navigationLink)
                        if let build = run.build { LabeledContent("构建版本",value:build) }
                        LabeledContent("已发送操作",value:String(run.accepted))
                        LabeledContent("已拒绝指令",value:String(run.declined))
                        let helps = run.actions.filter { $0.notice == .help }
                        if let last = helps.last {
                            let resumed = run.actions.contains { $0.atMs > last.atMs && $0.result == .accepted }
                            LabeledContent("求助提示次数",value:String(helps.count))
                            LabeledContent("求助后有输入",value:resumed ? "是" : "无")
                        }
                        if let last = run.performance?.lastInputMs {
                            LabeledContent("距最后一次输入",value:String(format:"%.1f 秒",Double(max(0,run.durationMs-last))/1000))
                        }
                        if let timeouts = run.performance?.navigationTimeouts {
                            LabeledContent("屏幕更新超时",value:String(timeouts))
                        }
                    }

                    Section {
                        LabeledContent("共享时长",value:"\(run.sharingMs/1000) 秒")
                        if let changes = run.usageChange, !changes.isEmpty {
                            ForEach(changes.indices,id:\.self) { i in
                                let change = changes[i]
                                let label = change.seconds == 604800 ? "每周" : "\(change.seconds/3600) 小时"
                                LabeledContent(label,value:change.points == 0 ? "无明显变化" : String(format:"已使用 %.2f%%",change.points))
                            }
                        } else if measuring && selected == 0 { Text("正在核对账号用量…").foregroundStyle(.secondary) }
                        else { Text("暂无可比较的用量记录。").foregroundStyle(.secondary) }
                    } header: { Text("预估用量") }
                    footer: { Text("根据会话期间的账号用量变化估算。其他会话、取整和延迟可能影响结果。") }

                    if let perf = run.performance {
                        Section {
                            if let span = perf.inputSpanMs {
                                LabeledContent("首次至末次输入",value:String(format:"%.2f 秒",Double(span)/1000))
                            }
                            if let frames = perf.navigationFrames, frames > 0 {
                                LabeledContent("跳转后画面更新",value:"平均 \((perf.navigationDelayMs ?? 0)/frames) 毫秒")
                            }
                            if let packets = perf.audioPackets {
                                LabeledContent("发送音频包",value:String(packets))
                                LabeledContent("发送视频包",value:String(perf.videoPackets ?? 0))
                                if let signal = perf.signalDetected {
                                    LabeledContent("实时通信信号",value:signal ? "已检测到" : "静音")
                                }
                                if let signal = perf.microphoneSignal {
                                    LabeledContent("麦克风信号",value:signal ? "已检测到" : "静音")
                                }
                                if let count = perf.audioRestarts {
                                    LabeledContent("麦克风重试次数",value:String(count))
                                }
                            }
                            if let taps = perf.tapFrames, taps > 0 {
                                LabeledContent("点击后画面更新",value:"平均 \((perf.tapDelayMs ?? 0)/taps) 毫秒")
                            }
                            if let moving = perf.movingFrames {
                                LabeledContent("延迟发送的动态帧",value:String(moving))
                            }
                            if let hits = perf.settleLimitHits {
                                LabeledContent("滚动等待达到两秒",value:String(hits))
                            }
                            LabeledContent("已拦截过期指令",value:String(run.actions.filter { $0.result == .oldView }.count))
                            LabeledContent("指令批次",value:String(perf.batches))
                            LabeledContent("等待画面",value:"\(perf.frameWaitMs) 毫秒")
                            LabeledContent("等待指令",value:String(format:"%.2f 秒",Double(perf.sleepMs)/1000))
                            LabeledContent("平均画面处理时间",value:"\(perf.renderMs/max(1,perf.rendered)) 毫秒")
                            LabeledContent("跳过重复帧",value:String(perf.skipped))
                        } header: { Text("性能") }
                        footer: { Text("画面处理包括缩放与去重。输入计时不包含启动和最后的语音回复。") }
                    }
                    Section("会话") {
                        LabeledContent("结束原因",value:run.end.map { reportLabel($0.rawValue) } ?? "报告不完整")
                        if let code = run.serviceCode {
                            LabeledContent("服务错误",value:code)
                            if let matched = run.errorReferencesLastReply {
                                LabeledContent("错误涉及上一条回复",value:matched ? "是" : "否")
                            }
                            if let ms = run.errorAfterReplyMs {
                                LabeledContent(ms < 0 ? "回复前发生错误" : "回复后发生错误",value:"\(abs(ms)) 毫秒")
                            }
                            if let ms = run.errorQueueMs { LabeledContent("错误排队时间",value:"\(ms) 毫秒") }
                        }
                        LabeledContent("时长",value:"\(run.durationMs/1000) 秒")
                        if let ms = run.phoneSetupMs { LabeledContent("手机设置",value:"\(ms) 毫秒") }
                        if let ms = run.firstSoundMs { LabeledContent("启动至首次声音",value:"\(ms) 毫秒") }
                        if let ms = run.connectionMs { LabeledContent("实时连接",value:"\(ms) 毫秒") }
                        LabeledContent("音频中断次数",value:String(run.interruptions))
                        LabeledContent("每秒画面帧数",value:String(format:"%.1f",run.fps))
                        LabeledContent("画面平均延迟",value:"\(run.meanFrameAgeMs) 毫秒")
                        LabeledContent("控制停顿次数",value:String(run.stalls))
                    }
                    Section("时间线 · 最新在前") {
                        if run.omitted > 0 { Text("已省略较早的 \(run.omitted) 条记录") }
                        ForEach(run.actions.indices.reversed(),id:\.self) { i in
                            let action = run.actions[i]
                            RunEventRow(action:action)
                        }
                    }
                    Section {
                        Button("删除历史记录",role:.destructive) { confirmDelete = true }
                            .confirmationDialog("删除本机所有会话报告？",isPresented:$confirmDelete,titleVisibility:.visible) {
                                Button("删除全部报告",role:.destructive) {
                                    do { try diagnostics.delete(); dismiss() } catch { failed = true }
                                }
                            }
                        if failed { Text("无法删除报告。") }
                    } footer: {
                        Text("本机保留最近 20 次会话报告，仅记录时间和操作类别，不保存截图、音频、输入内容或回复。")
                    }
                } else {
                    Text("暂无报告，下次会话的报告将显示在这里。")
                }
            }
            .navigationTitle("用量与历史记录")
            .task {
                history = diagnostics.history()
                usage = await account.usage()
                loading = false
                await diagnostics.waitForUsage()
                history = diagnostics.history()
                measuring = false
            }
            .refreshable { usage = await account.usage() }
            .toolbar { Button("完成") { dismiss() } }
        }
    }
}

private struct RunEventRow: View {
    let action: GlideReport.Action
    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            HStack {
                Text(reportLabel(action.notice?.rawValue ?? action.kind.rawValue))
                    .font(.subheadline.weight(.medium))
                if let scroll = action.scroll { Text(reportLabel(scroll.rawValue)).font(.caption) }
                Spacer()
                Text(String(format:"%.2f 秒",Double(action.atMs)/1000)).monospacedDigit()
            }
            if action.notice == nil {
                Text("\(reportLabel(action.result.rawValue)) · \(action.durationMs) 毫秒")
                if let link = action.link { Text(link.label) }
                if let pickup = action.pickupMs, let service = action.serviceMs {
                    Text("接收 \(pickup) 毫秒 · 应用服务 \(service) 毫秒")
                }
                if let ms = action.screenMs { Text("画面更新耗时 \(ms) 毫秒") }
                if action.timedOut == true { Text("屏幕更新超时").foregroundStyle(.orange) }
                if let delay = action.queueMs, delay > 0 { Text("排队 \(delay) 毫秒") }
            }
        }.font(.caption).foregroundStyle(.secondary)
    }
}

private func reportLabel(_ raw:String) -> String {
    let labels = [
        "stopped":"已停止","setupInterrupted":"准备中断","connectionFailed":"连接失败","phoneDisconnected":"手机断开",
        "channelClosed":"通道关闭","serviceEnded":"服务结束","serviceError":"服务错误","confirmation":"等待确认",
        "safetyBlocked":"安全拦截","hangup":"挂断","invalidEvent":"无效事件","replyFailed":"回复失败",
        "launch":"启动应用","shortcut":"快捷指令","home":"主屏幕","move":"移动","click":"点击","drag":"拖动",
        "hold":"长按","scroll":"滚动","hotkey":"组合键","press":"按键","text":"输入","release":"松开",
        "wait":"等待","sleep":"停顿","inspect":"观察","confirm":"确认","feedback":"反馈","unknown":"未知",
        "accepted":"已接受","processed":"已处理","ended":"已结束","paused":"已暂停","oldView":"画面过期",
        "frameTimeout":"画面超时","screenChanged":"屏幕已变更","safetyCheck":"安全检查","controlChanged":"控制权变更",
        "unreadable":"无法读取","inputUnavailable":"输入不可用","invalidAction":"操作无效","unsupported":"不支持",
        "deliveryFailed":"传送失败","contextChanged":"操作环境变更","fineUp":"微幅向上","fineDown":"微幅向下",
        "normalUp":"向上","normalDown":"向下","largeUp":"大幅向上","largeDown":"大幅向下","horizontal":"横向",
        "help":"需要协助","progress":"进度","done":"完成","reply":"回复","cleared":"已清除"
    ]
    return labels[raw] ?? "其他"
}
