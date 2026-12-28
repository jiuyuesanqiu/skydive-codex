import SwiftUI
import CellUse

struct GlidePanel: View {
    let model: ProbeModel
    @State private var vision = false
    @State private var command = "向下滚动"
    @State private var key = ""
    @State private var confirm = false
    @FocusState private var editing: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("控制模式", selection: $vision) {
                Text("本地").tag(false)
                Text("OpenAI 视觉").tag(true)
            }.pickerStyle(.segmented)
            Text("你想做什么？").font(.title2.bold())
            TextField("输入或口述指令", text: $command, axis: .vertical)
                .lineLimit(1...4).focused($editing).textFieldStyle(.roundedBorder)
            if vision {
                SecureField("OpenAI 接口密钥", text: $key)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .textFieldStyle(.roundedBorder).privacySensitive().focused($editing)
                Text("最多执行三次操作。每步都会将指令和完整截图发送给 OpenAI，并产生接口费用。请仅在无敏感信息的页面测试，点击可能不准确。")
            } else {
                HStack {
                    ForEach(["向下滚动", "点击 通用", "输入 Hello"], id: \.self) { sample in
                        Button(sample) { command = sample }.buttonStyle(.bordered).controlSize(.small)
                    }
                }
                Text("可输入「向上滚动」「向下滚动」「点击 通用」或「输入 Hello」。输入限 32 个可打印的 ASCII 字符。本地模式下截图保留在手机上。")
            }
            Text("请先准备目标应用。启动后四秒内切换过去，返回此处即可停止。")
                .font(.callout.bold())
            if let run = model.agentRun {
                Text("已接收 \(run.report.runner.acceptedInputCount) 次输入").bold()
                if run.report.runner.stopReason != nil { Text("操作已结束，请核对结果。") }
                Text(model.glideStatus)
                Text("关闭此页面并重新连接后可运行下一项任务。")
            } else {
                Button {
                    editing = false
                    confirm = true
                } label: {
                    Label("开始任务", systemImage: "play.fill").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(!model.canArmControlDemo || (vision ? key.isEmpty || command.isEmpty : GlideCommand.local(command) == nil && LabelAgent.label(command) == nil))
                if !model.canArmControlDemo { Text("请返回手机设置页面完成连接。").foregroundStyle(.secondary) }
            }
        }
        .font(.subheadline)
        .padding().background(.indigo.opacity(0.07), in: RoundedRectangle(cornerRadius: 22))
        .confirmationDialog(vision ? "向 OpenAI 发送截图并允许最多三次操作？" : "允许在下一个应用中执行一次操作？", isPresented: $confirm, titleVisibility: .visible) {
            Button("开始并切换应用") {
                model.armGlide(goal: command, key: vision ? key.trimmingCharacters(in: .whitespacesAndNewlines) : nil)
                key = ""
            }
        }
    }
}
