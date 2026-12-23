import Foundation

/// 将读热点、临时加入、确认后的核对与固件传输分开，测试时无需连接车辆或更改系统网络。
struct TftUpgradeNetwork {
    typealias Stage = (String) -> Void
    var read: @MainActor (VehicleBLEClient, @escaping Stage) async throws -> TftWiFiInfo = {
        try await $0.readTftWiFiInfo(onStage: $1)
    }
    var withHotspot: @MainActor (TftWiFiInfo, TftWiFiNetwork.JoinMode, Stage,
                                 @MainActor () async throws -> Void) async throws -> Void = {
        try await TftWiFiNetwork.withHotspot($0, mode: $1, onStage: $2, perform: $3)
    }
    var verify: @MainActor (TftWiFiInfo, TftWiFiNetwork.HotspotVerification) async throws -> Void = {
        try await TftWiFiNetwork.verifyCurrentHotspot($0, allowing: $1)
    }
}
