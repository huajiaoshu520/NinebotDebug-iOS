import Foundation

/// Only retry failures that happen before the theme service receives any bytes.
struct ThemeHotspotRecovery: LocalizedError, Identifiable {
    let id = UUID()
    let session: VehicleSession
    let hotspot: TftWiFiInfo
    let reason: TftWiFiNetwork.JoinError

    init?(session: VehicleSession, hotspot: TftWiFiInfo, reason: TftWiFiNetwork.JoinError) {
        switch reason {
        case .configurationFailed, .associationUnconfirmed, .ssidUnavailable, .differentNetwork:
            break
        case .userDenied, .notInForeground:
            return nil
        }
        self.session = session
        self.hotspot = hotspot
        self.reason = reason
    }

    var errorDescription: String? { reason.errorDescription }

    func confirmed(_ verification: TftWiFiNetwork.HotspotVerification,
                   for current: VehicleSession?) throws -> ManualTftHotspot {
        guard current == session else { throw BLEError.message("车辆连接已改变，请重新认证并核对仪表。") }
        return ManualTftHotspot(info: hotspot, verification: verification)
    }
}

extension AppModel {
    @MainActor
    func runThemeAction(_ action: ThemeAction,
                     session: VehicleSession,
                     manual: ManualTftHotspot? = nil,
                     makeClient: @escaping @Sendable (String) -> MTHClient = { MTHClient(host: $0) },
                     reconnect: @escaping @MainActor @Sendable (Int, Int) -> Void = { _, _ in },
                     progress: @escaping @MainActor @Sendable (Int) -> Void) async throws -> MTHCatalog {
        try Task.checkCancellation()
        guard vehicleSession == session, isOperationIdle, postFlash?.pending != true else {
            throw BLEError.message("请先完成蓝牙认证并结束其他操作")
        }
        var catalog: MTHCatalog?
        let live = TransferLive()
        extraBusy = true
        defer {
            live.finish(success: false, message: "主题操作已停止")
            extraBusy = false
        }
        appendLog("[NTM] \(action.logLabel) · \(manual == nil ? "自动核对热点" : "手动核对热点")")
        let hotspot: TftWiFiInfo
        if let manual {
            hotspot = manual.info
        } else {
            appendLog("[NTM] 通过蓝牙读取仪表热点信息")
            do { hotspot = try await upgradeNetwork.read(client, { _ in }) }
            catch {
                appendLog("[NTM] 读取仪表热点失败")
                throw error
            }
        }
        try Task.checkCancellation()
        guard vehicleSession == session else { throw BLEError.message("请重新认证") }
        do {
            let mode = manual?.mode ?? .automatic
            try await upgradeNetwork.withHotspot(hotspot, mode, {
                self.appendLog("[NTM] " + $0)
            }) {
                try Task.checkCancellation()
                guard self.vehicleSession == session else { throw BLEError.message("请重新认证") }
                var screen: ScreenAwake?
                defer { screen?.release() }
                if case .upload(let file, let activate) = action {
                    let setting = activate ? "上传后立即启用" : "仅保存，不自动启用"
                    let message = "「\(file.name)」\n\(file.data.count) 字节 · \(setting)\n\n将上传至仪表的空槽位。请保持 P 挡并打开「接收主题」页面。"
                    self.appendLog("[NTM] 已核对热点，等待确认上传，尚未发送主题")
                    try await self.confirmAfterJoining("确认上传", message: message, destructive: false,
                                                       hotspot: hotspot, mode: mode)
                    guard self.vehicleSession == session else { throw BLEError.message("车辆已改变，请重新认证") }
                    try await self.upgradeNetwork.verify(hotspot, mode.verification)
                    try Task.checkCancellation()
                    guard self.vehicleSession == session else { throw BLEError.message("车辆已改变，请重新认证") }
                    // Only after confirmation and hotspot verification. Backgrounding still cancels.
                    screen = ScreenAwake()
                    live.start("主题上传")
                }
                let host = hotspot.host
                let trace: @Sendable (String) -> Void = { [weak self] stage in
                    Task { @MainActor in self?.appendLog("[NTM] " + stage) }
                }
                let job = Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    let channel = makeClient(host)
                    channel.onReconnect = { attempt, limit in
                        Task { @MainActor in reconnect(attempt, limit) }
                    }
                    return try action.run(client: channel, session: session, onStage: trace) { value in
                        Task { @MainActor in
                            live.report(value, value >= 100 ? "正在核对槽位" : "正在上传主题")
                            progress(value)
                        }
                    }
                }
                catalog = try await withTaskCancellationHandler(operation: { try await job.value }, onCancel: { job.cancel() })
            }
            try Task.checkCancellation()
            guard self.vehicleSession == session else { throw BLEError.message("车辆已改变，请重新读取主题槽位。") }
            guard let catalog else { throw BLEError.message("未收到主题槽位信息，请刷新重试。") }
            live.finish(success: true, message: "已核对主题槽位")
            return catalog
        } catch let reason as TftWiFiNetwork.JoinError {
            if reason == .userDenied {
                appendLog("[NTM] 已取消加入热点，未发送请求")
                throw CancellationError()
            }
            appendLog("[NTM] 热点检查中止，\(reason.localizedDescription)")
            try Task.checkCancellation()
            guard self.vehicleSession == session,
                  let retry = ThemeHotspotRecovery(session: session, hotspot: hotspot, reason: reason)
            else { throw reason }
            throw retry
        } catch let error as MTHSavedInactive {
            live.finish(success: true, message: "主题已保存，未启用")
            appendLog("[NTM] " + error.localizedDescription)
            throw error
        } catch {
            appendLog((Task.isCancelled || error is CancellationError) ? "[NTM] 已取消操作" : "[NTM] 本次操作未完成，请检查上方应答")
            throw error
        }
    }
}
