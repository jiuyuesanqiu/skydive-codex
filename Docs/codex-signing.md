# 在另一台 iPhone 上使用个人签名

电脑 MCP 和 iPhone 应用分别安装。已经有本项目 Build 81+ 时，换电脑不必重签。新手机要单独完成开发者信任、Phone control 配对和本地 VPN 授权。iOS 客户端当前目标为 iOS 27 真机。

## 先看签名能力

个人付费开发者和组织团队可按各自账号的实际能力签名。请核对描述文件是否覆盖目标手机、匹配当前证书及每个组件的 App ID。主应用和隧道必须都允许 Network Extensions 的 packet-tunnel-provider。免费 Personal Team 或只有一个通用证书的签名服务不能保证支持。本机控制还依赖可用的开发者服务和开发者镜像。

- [Apple 的 iOS 权限表](https://developer.apple.com/help/account/reference/supported-capabilities-ios/)
- [主应用权限](../Templates/EmbeddedTunnel/Host.entitlements) 和 [隧道权限](../Templates/EmbeddedTunnel/Tunnel.entitlements)
- [项目中的嵌入式隧道](embedded-tunnel.md)

## Windows 快速安装

优先按 [安装入口](../AGENTS.md#windows) 选择 SignedIpa 或 SigningDir。SigningDir 路线使用 [zsign v1.1.3](https://github.com/zhlynn/zsign/releases/tag/v1.1.3) 的 Windows x64 版本，下载后检查 SHA-256。签名前检查描述文件中的目标设备、有效期、团队、扩展权限以及证书匹配情况。最终签名由 iOS 验证，脚本的元数据检查不能替代系统验签。当前没有使用真实个人证书在 Windows 上完整实测。下方为需要手动处理时的步骤。

## 已有未签名 IPA

从本仓库 Releases 选择与源码匹配的未签名包并核对 SHA-256。保留原文件。把个人账号实际注册的主应用 Bundle ID 传给以下脚本，示例值仅表示格式。

```sh
python Scripts/prepare-ipa.py Skydive-81-unsigned.ipa local-prepared.ipa org.example.myphone
```

这一步仅调整标识符。脚本会同时改主应用、两个扩展和后台任务通配符。交给已配置的本地签名工具完成签名，不要让签名工具再随机换包名。

| 组件 | 标识符相对主包名 B 的关系 |
| --- | --- |
| Skydive | B |
| 隧道扩展 | B.tunnel |
| 灵动岛扩展 | B.activity |
| 主应用 BGTaskSchedulerPermittedIdentifiers | B.probe.* |

为三个目标分别匹配描述文件，先签嵌套框架及扩展，最后签主应用。确认签名后包名、权限和描述文件一致，再安装到指定真机。不要把证书私钥、密码、描述文件、已签名包或本机连接配置上传 GitHub。该仓库不提供个人签名凭据。

## 有 Mac 和 Xcode 时从源码构建

按 [上游构建步骤](../UPSTREAM.md#build-for-iphone) 准备依赖，把 Config/Local.xcconfig.example 复制成 Config/Local.xcconfig，在本机填写 PROBE_BUNDLE_ID 和 PROBE_TEAM。工程会派生两个扩展标识。只有需要把某台 Mac 的手动连接资料内置到个人构建时才使用 Bridge/setup.py。可分发的未签名包不要放入 Config/CodexLocal.plist。

## 安装后

首次在手机打开 Settings → Phone control 完成配对，系统提示时授权本地网络和 VPN。电脑用 iphone_start 验证，若发现多个副本，请指定实际包名。签名到期、换团队或换包名可能需要重新安装并配对。不要覆盖另一台手机的设置。
