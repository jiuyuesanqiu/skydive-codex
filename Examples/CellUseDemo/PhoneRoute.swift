import Foundation
import CellUseTunnel
import PhoneProbeCore
import NetworkExtension

enum PhoneRouteFailure: LocalizedError {
    case noTunnel, ownTunnel, localAddress

    var errorDescription: String? {
        switch self {
        case .noTunnel: "未检测到通往 10.7.0.1 的 VPN 路由。请先连接已配置回环的 Clash Mi，再重试。"
        case .ownTunnel: "当前仍连接着 Skydive 内置 VPN。请在 Clash Mi 中连接原有配置，再返回重试。"
        case .localAddress: "10.7.0.1 被用作本机接口地址，无法用于回环。请检查 Clash Mi 的回环设置。"
        }
    }
}

@MainActor extension ProbeModel {
    // External mode is deliberately fail-closed. Never save, start or stop a VPN
    // on behalf of an external provider. The native session verifies pairing.
    var usesEmbeddedRoute: Bool { UserDefaults.standard.bool(forKey:"skydive.useEmbeddedVPN") }

    func preparePhoneRoute() async throws {
        if usesEmbeddedRoute {
            do { try await localConnection.connect(displayName:"Skydive") }
            catch is CancellationError { throw CancellationError() }
            catch { throw GlideReconnectError.tunnel }
            return
        }
        let route = try ConnectionRoute(mode:.localVPN, peer:TunnelConfiguration.standard.deviceAddress)
        for attempt in 0..<8 {
            try Task.checkCancellation()
            switch VPNRouteCheck.status(for:route) {
            case .tunnel:
                let profiles = try? await NETunnelProviderManager.loadAllFromPreferences()
                try Task.checkCancellation()
                if profiles?.contains(where: { manager in
                    let provider = manager.protocolConfiguration as? NETunnelProviderProtocol
                    return provider?.providerBundleIdentifier == localConnection.providerBundleIdentifier &&
                        [.connected, .connecting, .reasserting].contains(manager.connection.status)
                }) == true { throw PhoneRouteFailure.ownTunnel }
                return
            case .localAddress: throw PhoneRouteFailure.localAddress
            default:
                if attempt < 7 { try await Task.sleep(for:.milliseconds(250)) }
            }
        }
        throw PhoneRouteFailure.noTunnel
    }

    func routeFailureMessage(_ error: Error) -> String {
        if let failure = error as? PhoneRouteFailure { return failure.localizedDescription }
        if let failure = error as? GlideReconnectError {
            switch failure {
            case .tunnel: return "内置 VPN 启动失败，请检查系统授权。"
            case .portrait: return "请解锁 iPhone 并保持竖屏。"
            case .pairing, .choose: return "请打开设置 → Phone control，检查本机配对。"
            case .network: return "请检查 Wi-Fi 和本地网络权限。"
            case .busy: return "手机控制正在使用，请稍后重试。"
            case .unavailable: break
            }
        }
        return usesEmbeddedRoute ? "请检查本机配对和内置 VPN。" :
            "未能建立本机控制会话。请检查 Clash Mi 的 10.7.0.1 回环、手机配对和开发者服务。"
    }
}
