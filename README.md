# 用电脑上的 Codex 给 iPhone 发送中文任务

例如你在电脑上说「用手机计算器算一下 123 × 456，告诉我屏幕上的结果」。Codex 只发一条任务。手机上的 Skydive 建立自己的实时 AI 会话，把屏幕分享给 OpenAI，接收并执行操作，向电脑报告进度、求助或结果。文字任务无需手机麦克风。手机仍然需要能访问 OpenAI、登录 ChatGPT 并具有 Skydive 权限。第三方服务协议可能改变。

## 第一次使用

1. 安装 [Build 83](https://github.com/jiuyuesanqiu/skydive-codex/releases/tag/build-83) 或更高版本的手机端，并更新电脑端桥接。已签名设备包请直接覆盖安装，不要卸载。私有发布页提供未签名原包。
2. 在手机「设置 → 控制通道」选择现有 Clash Mi 回环或内置 VPN。首次在「手机控制」中完成配对，再点「测试手机控制」。
3. 在首页登录 ChatGPT，打开「允许电脑发起 AI 任务」。这个开关授权已配对电脑发起屏幕共享并消耗账号额度，退出登录后需重新开启。不要在屏幕显示敏感信息时使用。
4. 电脑调用 `iphone_task`，以返回的 task_id 调用 `iphone_task_status`。随时可用 `iphone_task_cancel` 或在手机上停止。不要重复发送状态未知的任务。

## 任务如何执行

```mermaid
sequenceDiagram
    participant C as 电脑 Codex
    participant B as 本地桥接
    participant S as iPhone 上的 Skydive
    participant A as Skydive 实时服务
    C->>B: iphone_task 中文任务
    B->>S: 按需唤起，发送唯一任务编号和文字
    S-->>C: 返回任务编号与连接状态
    S->>A: 建立 WebRTC，首帧就绪后提交文字
    A-->>S: 确认接收
    loop 手机自主执行
        S->>A: 手机屏幕
        A->>S: 下一步操作或反馈
        S->>S: 执行触控，等待画面变化
        C->>S: 通过桥接查询任务进度
        S-->>C: 状态与操作数
    end
    A-->>S: 完成或需要协助
    S->>S: 结束本次实时共享
    S-->>C: 查询返回最终结果
```

电脑默认不逐步看图点击。原来的直接控制工具仅用于手动调试，任务期间互斥。需要手机语音控制时先断开电脑控制，点击「开始语音会话」。

## 使用已有 Clash Mi 回环

已配置 Clash Mi 的手机只需保持连接。Skydive 设置 → 控制通道默认选「现有 VPN · Clash Mi」。点 Test phone control 确认本机回环可用，测试不启动 AI 会话。若检测失败，应用不会自动顶掉原 VPN。没有外部回环的用户可手动选择「Skydive 内置 VPN」。

从旧版本更新时使用相同团队和包名的已签名 IPA 覆盖安装，Windows 端更新仓库后给 install.ps1 传 -SignedIpa 参数。请勿先卸载。

## 交给另一台电脑上的 Codex

把下面这段话发给 Codex 即可。仓库是私有的，目标电脑需要能读取它。

> 请安装 https://github.com/jiuyuesanqiu/skydive-codex 。先读 AGENTS.md 和 Bridge/README.md。按当前电脑系统配置 MCP，自动识别我的手机和 Skydive 包名。如需新装 iOS 客户端，按我这台设备和个人签名处理。完成后直接从电脑唤起 Skydive，获取截图，验证控制。遇到问题按仓库里的消息流程定位。

Windows 只需一个安装入口 [install.ps1](install.ps1)。已有改造版会跳过重装。新手机可传 `-SignedIpa` 指定已签名包，或传 `-SigningDir` 指定个人签名材料目录，由 [安装器](Bridge/provision_phone.py) 准备和重签现成 IPA。无需 Windows 编译 Swift。详见 [安装参数](AGENTS.md#windows)。

## 启动、控制、恢复分别由谁负责

| 环节 | 工作方式 | 修改入口 |
| --- | --- | --- |
| 找到设备 | 识别当前配对手机与已安装应用，允许个人签名换包名 | [discovery.py](Bridge/discovery.py) |
| 从电脑唤起 | Mac 通过 devicectl，Windows 通过 pymobiledevice3 的 CoreDevice 应用服务 | [bridge.py](Bridge/bridge.py) 中的 wake、[device.py](Bridge/device.py) |
| 消息传输 | MCP 工具转成本地请求，再通过 WSS 发到手机 | [bridge.py](Bridge/bridge.py) 中的 mcp、call、rpc、run_relay |
| 手机上执行 | 手机接收 JSON，从本机画面取图或向设备会话发送动作 | [MacControl.swift](Examples/CellUseDemo/MacControl.swift) 中的 developerLaunch、connect、perform |
| 断线恢复 | 网络短断时手机重连。后台被系统结束时，下一次从电脑重新唤起 | [控制协议与故障定位](Bridge/README.md) |

## 使用前提

- 手机要能运行当前 iOS 27 客户端，已解锁并开启开发者模式。首次要完成系统信任、手机本机配对、本地网络及 VPN 授权。
- 首次建议用 USB 线连接电脑，同时保持电脑和手机局域网互通。USB 用于设备发现和开发者服务，动作和截图走局域网。能否拔线自动唤起取决于电脑能否无线发现已配对设备。
- 会话没有人为时长或空闲上限。iOS 仍可能结束后台任务。重新唤起会把 Skydive 带到前台，原来操作的 App 可能需要重新打开。
- 切换到另一台手机时，不要复制旧设备的证书、私钥、配对记录或个人配置。

[接手与安装](AGENTS.md) · [消息协议、示例和排错](Bridge/README.md) · [更换手机及签名](Docs/codex-signing.md) · [上游项目说明](UPSTREAM.md)

本项目基于 [JuanQuenga/skydive-ios](https://github.com/JuanQuenga/skydive-ios) 的 1045601 修改，是非官方客户端。保留上游 [许可证](LICENSE) 和 [第三方声明](THIRD_PARTY_NOTICES.md)。
