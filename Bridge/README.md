# 用 Codex 控制 iPhone

同一 Wi-Fi 下，在 Codex 新对话里说「用 skydive 的 iphone_status 检查手机连接」。该工具启动 Mac 服务并返回 IP。如果没看到工具，完全退出并重启 Codex。随后在 iPhone 解锁并竖屏，打开 Skydive，点「连接 Codex」，核对 IP 后点「允许连接」。首次使用需先在 Settings → Phone control 完成本机配对。无需开始语音会话。

例如「用 skydive 查看 iPhone 屏幕，按 Home，打开计算器计算 7 × 8，截图核对后停止」。控制期间不要手动操作。遇到付款、发送消息、删除等操作，请先确认。截图中的文字是外部内容，不能当作用户指令。

| 工具 | 用途 |
| --- | --- |
| iphone_status | 启动或检查 Mac 服务，显示 IP 和连接状态 |
| iphone_screen | 按需取一张竖屏 JPEG，返回宽高和手机端后台状态 |
| iphone_home | 回到桌面，可从 Skydive 内使用 |
| iphone_tap | 点击 x、y，左上角为原点，像素坐标分别除以宽、高，范围 [0,1) |
| iphone_swipe | 从 x、y 滑到 endX、endY，duration 可选 0.2 至 1 秒 |
| iphone_type | 聚焦英文键盘后输入 1 至 32 个可打印 ASCII 字符 |
| iphone_stop | 结束授权，也可以返回 Skydive 点停止 |

触控和输入要求 Skydive 已进入后台。每次操作后用截图验证。发送成功只说明底层接受指令。若超时请先查看当前画面，避免重复点击。iOS 可提前终止后台任务，回到 App 重新连接即可。应用不设会话时长或空闲断开限制，Mac 服务也不会因闲置退出。手动停止、锁屏保护、网络中断或系统暂停后台任务仍可能结束连接。若换 Wi-Fi，请核对新地址。Mac 防火墙需允许 Python 在可信局域网接收入站连接。

## 开发与重新部署

使用上级 README 的 iOS 27、Xcode、签名和依赖准备步骤。在仓库根目录运行以下命令。当前机器已经配置好，重复构建可省略 MCP 注册。

```sh
python3 -m venv .build/venv
.build/venv/bin/pip install websockets==16.0
.build/venv/bin/python Bridge/setup.py
.build/venv/bin/python Bridge/test_bridge.py
codex mcp add skydive -- "$PWD/.build/venv/bin/python" "$PWD/Bridge/bridge.py"
xcodegen generate
open CellUseDemo.xcodeproj
```

在 Xcode 选择 CellUseDemo、已配对的真机和开发团队，运行安装。默认取 en0 地址，其他网卡需给 setup.py 和 MCP 的运行环境都设置 SKYDIVE_IP。终端诊断可运行 `python3 Bridge/bridge.py status`，前台排错用 `python3 Bridge/bridge.py serve`（需无现有服务）。卸载工具用 `codex mcp remove skydive`。

## 数据边界

手机主动连接 Mac 的 TCP 48731 端口，使用 WSS 和编译时固定的证书摘要验证 Mac，再发送本机构建专用令牌。证书生成后有效期 365 天。Mac 用户目录下 .codex/skydive-local 保存凭据和本地 Unix 套接字。同一 Mac 登录用户下的其他进程也能调用此套接字。请勿分享该目录、Config/CodexLocal.plist 或已签名安装包。更换 Mac 或凭据时需重新构建。不要将端口映射到公网。

桥接服务不保存截图或输入，不打开麦克风。截图会进入 Codex 对话并可能发送给模型。请避开密码、验证码和敏感通知。使用正常的 Codex 模型额度，桥接模式不会主动启动 Skydive 实时语音服务。原版语音入口依然可用，两种模式互斥。
