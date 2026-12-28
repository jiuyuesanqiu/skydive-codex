# 用电脑上的 Codex 操作 iPhone

你在电脑上说「打开计算器，算一下 7 × 8」。**Codex 看手机截图，决定下一步，发消息给 iPhone 上的 Skydive。Skydive 在手机上完成点击、滑动或输入，再把执行结果传回电脑。** Codex 再看一张截图，确认手机真的显示了 56。

Windows 和 Mac 用同一套指令。手机端需要本仓库改造过的 Skydive（Build 81 或以后）。正常使用无需在手机点 Start session，也不会为此打开麦克风。原来的语音模式仍可单独使用。

## Build 82 · 使用已有 Clash Mi 回环

已配置 Clash Mi 的手机只需保持连接。Skydive 设置 → 控制通道默认选「现有 VPN · Clash Mi」。点 Test phone control 确认本机回环可用，测试不启动 AI 会话。若检测失败，应用不会自动顶掉原 VPN。没有外部回环的用户可手动选择「Skydive 内置 VPN」。此更新不改变原版 ChatGPT 登录及 WebRTC 会话，也没有增加电脑向 AI 发送自然语言的功能。

从 81 更新时使用相同团队和包名的已签名 IPA 覆盖安装，Windows 端更新仓库后给 install.ps1 传 -SignedIpa 参数。请勿先卸载。

## 交给另一台电脑上的 Codex

把下面这段话发给 Codex 即可。仓库是私有的，目标电脑需要能读取它。

> 请安装 https://github.com/jiuyuesanqiu/skydive-codex 。先读 AGENTS.md 和 Bridge/README.md。按当前电脑系统配置 MCP，自动识别我的手机和 Skydive 包名。如需新装 iOS 客户端，按我这台设备和个人签名处理。完成后直接从电脑唤起 Skydive，获取截图，验证控制。遇到问题按仓库里的消息流程定位。

Windows 只需一个安装入口 [install.ps1](install.ps1)。已有改造版会跳过重装。新手机可传 `-SignedIpa` 指定已签名包，或传 `-SigningDir` 指定个人签名材料目录，由 [安装器](Bridge/provision_phone.py) 准备和重签现成 IPA。无需 Windows 编译 Swift。详见 [安装参数](AGENTS.md#windows)。

## 一条指令是怎么执行的

```mermaid
sequenceDiagram
    participant U as 用户
    participant C as 电脑上的 Codex
    participant B as 电脑上的桥接服务
    participant S as 手机里的 Skydive
    participant P as iPhone 系统
    U->>C: 用手机算一下 7 × 8
    C->>B: iphone_start
    B->>S: 通过开发者配对启动应用，交付本次连接参数
    S->>P: 恢复本机屏幕与触控会话
    S->>B: 手机主动建立加密 WebSocket，验证身份
    B-->>C: ready
    C->>B: iphone_home
    B->>S: home
    S->>P: 回到桌面
    loop 每一步都根据最新画面判断
        C->>B: iphone_screen
        B->>S: screen
        S-->>B: JPEG、宽高、前后台状态
        B-->>C: 图像
        C->>B: 选择点击、滑动或输入
        B->>S: 带参数及过期时间的 JSON 消息
        S->>P: 在手机上执行原生动作
        S-->>C: 经桥接服务返回发送结果
    end
    C->>B: iphone_screen 核对最后画面
    B-->>C: 计算器显示 56
    C-->>U: 结果是 56
```

**自然语言由电脑理解，手机接收具体动作。** 比如电脑发 `{"op":"tap","x":0.5,"y":0.5,"expires":…}`，意思是点击当前屏幕中心。手机返回 `{"sent":true}` 只代表触控已发出。按钮有没有生效，要由 Codex 看下一张截图判断。

### 启动、控制、恢复分别由谁负责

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
