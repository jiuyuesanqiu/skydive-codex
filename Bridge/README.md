# Codex 如何把电脑上的消息变成 iPhone 动作

## Build 83 主路径 · 手机 AI 执行

| 工具 | 参数 | 含义 |
| --- | --- | --- |
| iphone_task | text，1 至 2048 字符 | 电脑仅发一次自然语言目标，返回 task_id |
| iphone_task_status | task_id | 查询阶段、最近回复、动作数和是否结束 |
| iphone_task_cancel | task_id | 停止指定任务，保留电脑通道 |

[桥接服务](bridge.py) 经加密连接把文字送到 [MacControl](../Examples/CellUseDemo/MacControl.swift)。手机校验本机授权、账号和配对状态后，调用 [GlideLive](../Examples/CellUseDemo/GlideLive.swift) 创建专用 WebRTC 会话。收到 session.created 且首帧已提交时，通过数据通道发送一次 input.text.append。只有对应的 input.accepted 才放行操作。进度来自 computer.label.updated，回复来自 computer.ink 的 text1。手机根据 [ComputerTask](../Examples/CellUseDemo/ComputerTask.swift) 区分连接、已提交、执行中、完成、求助、取消和失败。完成与求助使用约定前缀 [done] 和 [help]，缺少明确结果不报成功。结束即关闭本次 AI 会话，电脑中继把最后一次已收取的终态回复保存在内存中，断开后仍可按编号查询。停止控制或重启中继后清除。断线前没有收到结果时请勿自动重发。

命令行可用 `python Bridge/bridge.py task '{"text":"打开计算器，计算 123 × 456"}'`，再用 `python Bridge/bridge.py task_status '{"task_id":"替换成返回的编号"}'` 查询。Windows 建议直接用 MCP，避免 PowerShell 的 JSON 转义问题。

协议参考 [Freefall 的文字事件说明](https://github.com/colonelpanic8/freefall/blob/main/docs/protocol.md)。没有官方兼容性保证。单元测试运行 `bash Tests/ComputerTask/run.sh` 和 `python Bridge/test_bridge.py`。

## 备用路径 · 直接控制

用户说「用手机算 7 × 8」。电脑上的 Codex 把任务拆成一系列工具调用。手机只处理当前这一条消息。不会把整句任务送进手机的语音模型。

1. 调 `iphone_start`。健康的会话会被复用。冷启动时，电脑通过 Apple 开发者通道启动已装好的 Skydive，并交付电脑 IP、TLS 证书摘要、连接凭据和时间戳。iOS 入口是 [GlideHome.swift](../Examples/CellUseDemo/GlideHome.swift) 调用 `developerLaunch`。参数只供本次进程使用。
2. 手机调用 [restorePhone](../Examples/CellUseDemo/GlideReconnect.swift) 恢复本机隧道和设备会话。第一次必须已完成 手机控制 配对。手机主动连到电脑的 `wss://<电脑局域网 IPv4>:48731/phone`，先校验电脑证书摘要，再发送令牌与会话 ID。电脑回复 `ready`。内部 `health` 还会检查输入就绪和画面新鲜度。
3. 调 `iphone_screen` 看画面。Skydive 在前台时，先调 `iphone_home` 回桌面。然后下滑打开搜索，确认搜索框已聚焦后输入 `calculator`，等结果出现再点计算器。每步都根据当前截图调整。不要把固定坐标当成可跨机型的脚本。
4. 找到 7、×、8、= 的中心依次点击，确认计算器显示 56。向用户报告已验证的结果。需要结束时调用 `iphone_stop`。用户希望继续连接时可留着会话。

## 一次点击经过哪些代码

假设截图是 1260 × 2736，按钮中心是 (315, 1368)。以左上为原点，向右和向下为正。x = 315 / 1260 = 0.25，y = 1368 / 2736 = 0.5。若画面缩放过，像素与宽高必须使用同一个尺寸，先去掉黑边。

**电脑侧 MCP** 由 Codex 生成如下调用。

```json
{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"iphone_tap","arguments":{"x":0.25,"y":0.5}}}
```

[bridge.py](bridge.py) 的 `mcp` 去掉工具名前缀，`call` 校验参数，`rpc` 通过本地通道交给 `run_relay`。服务每次只发送一个动作。实际发到手机的消息等价于以下 Python 表达式生成的 JSON，时间戳在发送时计算。

```python
json.dumps({"op": "tap", "x": 0.25, "y": 0.5, "expires": time.time() + 6})
```

**手机侧执行** 由 [MacControl.swift](../Examples/CellUseDemo/MacControl.swift) 的 `perform` 负责。文件名沿用了最早的 Mac 实现，Windows 走相同入口。手机检查消息未过期、仍在原会话、竖屏画面足够新，输入时 Skydive 已退到后台。随后依次调用以下代码。

- [PhoneAction](../Sources/CellUse/PhoneAgent.swift) 校验坐标、文本和时长。
- [PhoneInputDelivery.deliver](../Sources/CellUse/PhoneInputDelivery.swift) 把点击、拖动或输入转换成触控阶段和按键事件，执行期间继续检查当前上下文。
- [CellUseRuntime.nativeCommand](../Runtime/Sources/CellUseRuntime/CellUseRuntime.swift) 根据真实帧尺寸转换事件，再经 `device.command` 送进 iPhone 本机设备会话。电脑不需要控制镜像窗口。

**结果返回** 分两次。先回 `{"sent":true}` 或错误。下一次 `iphone_screen` 从 [ProbeModel.latestFrame](../Examples/CellUseDemo/ProbeModel.swift) 读取最新画面，手机返回 Base64 JPEG、width、height、background，桥接服务再转成 MCP 的 image 和 text 两段内容。画面来自手机流，指令返回与 UI 绘制不同步，需要等待动画完成并重新观察。

## 工具与消息

| MCP 工具 | 手机上收到的 op | 参数或返回值 |
| --- | --- | --- |
| iphone_status | 无，读取电脑端状态 | connected、reconnects、last_disconnect，历史字段 mac 表示当前电脑 IP |
| iphone_start | 启动过程和内部 health | ready、background、work。唤起时可能重启现有 Skydive 进程 |
| iphone_screen | screen | 按需返回 JPEG 和尺寸，断开时尝试唤起 |
| iphone_home | home | 回到桌面，断开时尝试唤起 |
| iphone_tap | tap | x、y 都在 [0,1) |
| iphone_swipe | swipe | x、y、endX、endY，duration 可选 0.2 至 1 秒 |
| iphone_type | type | text，英文键盘，1 至 32 个可打印 ASCII 字符 |
| iphone_stop | stop | 结束当前控制，拒绝该会话再次连接 |

## 按症状定位

| 现象 | 先检查什么 | 处理 |
| --- | --- | --- |
| Codex 说找不到 skydive | `codex mcp get skydive`，直接运行 bridge.py status | 工具没加载和手机离线是两件事。前者先用 CLI，重载 Codex 后再看 MCP |
| 找不到手机或 App | [discovery.py](discovery.py) | 查 Apple 设备服务、数据线、信任、开发者模式、实际包名。多台设备明确指定目标 |
| App 打开却连不上 | [device.py](device.py)、developerLaunch、restorePhone | 确认是 Build 81+，两端时间同步，设备已配对，Wi-Fi 可达电脑 TCP 48731。检查 VPN、访客网隔离和防火墙 |
| connected 为真但不能操作 | 再调 iphone_start 查 health | WebSocket 在线不等于屏幕与触控都就绪。检查竖屏、解锁、输入状态和当前帧 |
| 提示需要离开 Skydive | background 为 false | 先 home，等桌面稳定，再截图 |
| transport-lost | Wi-Fi、电脑是否睡眠、服务进程是否仍在 | 手机进程仍能运行时按 1、2、4、8 秒重连，之后每次等 8 秒。恢复后先截图 |
| background-ended | [ContinuedWork.swift](../Examples/CellUseDemo/ContinuedWork.swift) 的 expirationHandler | iOS 结束任务或用户在系统界面取消。若用户仍要求操作，下一次 start 或 screen 重新唤起，重新定位目标。尊重用户停止 |
| locked 或 stopped | 手机保护状态、用户是否已手动停止 | 等待用户解锁或明确发起新任务 |
| reply-timeout 或结果未知 | 请求可能已经生效 | 先看画面和业务结果。禁止盲目重发输入、点击、付款或提交 |

服务不设会话时长限制。单条动作 6 秒过期是为了防止旧点击落到新页面。Mac 本地通道使用 Unix 套接字，Windows 用 TLS 回环端口 48732 和独立本地凭据。电脑和手机只在可信局域网通信。不要公开端口，不要把连接密钥、用户输入或截图写进日志。截图会进入 Codex 对话，可能交给模型处理。

## 改动协议时

按 [电脑工具表及校验](bridge.py) → [手机 Request 与 perform](../Examples/CellUseDemo/MacControl.swift) → [输入验证](../Sources/CellUse/PhoneAgent.swift) → [原生事件转换](../Runtime/Sources/CellUseRuntime/CellUseRuntime.swift) 顺序检查。补 [测试](test_bridge.py) 和上表。只改电脑端无需重签手机，改 Swift 则要更新手机安装。先用可逆动作验证，确认截图反映真实结果。
