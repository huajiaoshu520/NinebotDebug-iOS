import Foundation
import NetworkExtension
import UIKit

@MainActor
enum TftWiFiNetwork {
    enum JoinMode {
        case automatic
        case manual
    }

    enum JoinError: LocalizedError, Equatable {
        case userDenied
        case configurationFailed(Int)
        case associationUnconfirmed
        case notInForeground
        case ssidUnavailable
        case differentNetwork

        var errorDescription: String? {
            switch self {
            case .userDenied:
                return "未允许加入仪表 Wi-Fi。本次未开始写入。"
            case .configurationFailed(let code):
                return "系统未能加入仪表热点（错误 \(code)）。请检查仪表热点与签名的 Hotspot Configuration 权限。"
            case .associationUnconfirmed:
                return "未确认连接到仪表热点。请检查热点及签名的 Access WiFi Information 权限。"
            case .notInForeground:
                return "请回到 App 前台，再检查仪表热点。"
            case .ssidUnavailable:
                return "系统未提供当前 Wi-Fi 名称。请确认已连接仪表热点，并检查 App 的精确位置授权和签名的 Access WiFi Information 权限。"
            case .differentNetwork:
                return "当前 Wi-Fi 与仪表热点名称不一致。请在「设置」中连接本页显示的热点。"
            }
        }
    }

    static func withHotspot(
        _ hotspot: TftWiFiInfo,
        mode: JoinMode = .automatic,
        onStage: (String) -> Void,
        perform: () async throws -> Void
    ) async throws {
        try Task.checkCancellation()
        if mode == .manual {
            try await verifyCurrentHotspot(hotspot)
            onStage("TFT Wi-Fi：已确认连接到仪表热点")
            try await perform()
            return
        }
        if matches(await NEHotspotNetwork.fetchCurrent(), hotspot) {
            try Task.checkCancellation()
            onStage("TFT Wi-Fi：已确认连接到仪表热点")
            try await perform()
            return
        }

        let manager = NEHotspotConfigurationManager.shared
        let configuration: NEHotspotConfiguration
        if hotspot.passphrase.isEmpty {
            configuration = NEHotspotConfiguration(ssid: hotspot.ssid)
        } else {
            configuration = NEHotspotConfiguration(
                ssid: hotspot.ssid, passphrase: hotspot.passphrase, isWEP: false
            )
        }
        configuration.joinOnce = true

        var addedConfiguration = false
        defer {
            if addedConfiguration {
                manager.removeConfiguration(forSSID: hotspot.ssid)
            }
        }

        onStage("TFT Wi-Fi：正在加入仪表热点，请允许系统连接")
        do {
            try await manager.apply(configuration)
            addedConfiguration = true
        } catch {
            try Task.checkCancellation()
            let failure = error as NSError
            guard failure.domain == NEHotspotConfigurationErrorDomain else {
                throw JoinError.configurationFailed(failure.code)
            }
            switch failure.code {
            case NEHotspotConfigurationError.alreadyAssociated.rawValue:
                break
            case NEHotspotConfigurationError.userDenied.rawValue:
                throw JoinError.userDenied
            default:
                throw JoinError.configurationFailed(failure.code)
            }
        }

        let deadline = DispatchTime.now() + .seconds(15)
        repeat {
            try Task.checkCancellation()
            if matches(await NEHotspotNetwork.fetchCurrent(), hotspot) {
                try Task.checkCancellation()
                onStage("TFT Wi-Fi：已确认连接到仪表热点")
                try await perform()
                return
            }
            try await Task.sleep(nanoseconds: 400_000_000)
        } while DispatchTime.now() < deadline

        throw JoinError.associationUnconfirmed
    }

    static func verifyCurrentHotspot(_ hotspot: TftWiFiInfo) async throws {
        guard UIApplication.shared.applicationState == .active else { throw JoinError.notInForeground }
        let current = await NEHotspotNetwork.fetchCurrent()
        try Task.checkCancellation()
        guard UIApplication.shared.applicationState == .active else { throw JoinError.notInForeground }
        try validate(currentSSID: current?.ssid, hotspot: hotspot)
    }

    private static func matches(_ current: NEHotspotNetwork?, _ hotspot: TftWiFiInfo) -> Bool {
        (try? validate(currentSSID: current?.ssid, hotspot: hotspot)) != nil
    }

    nonisolated static func validate(currentSSID: String?, hotspot: TftWiFiInfo) throws {
        guard let currentSSID else { throw JoinError.ssidUnavailable }
        // Wi-Fi SSIDs are byte identifiers. Swift String equality normalizes Unicode.
        guard !currentSSID.isEmpty, currentSSID.utf8.elementsEqual(hotspot.ssid.utf8) else {
            throw JoinError.differentNetwork
        }
    }
}
