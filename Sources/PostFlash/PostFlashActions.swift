import Foundation
import CoreBluetooth

extension AppModel {
    func cancelPostFlash(clear: Bool = false) {
        postFlashTask?.cancel()
        postFlashTask = nil
        if postFlash?.pending == true {
            updatePostFlash(.unverified, "已停止自动核对，请在仪表重启后手动确认版本。")
        }
        if clear { postFlash = nil }
    }

    /// 只由传输、校验和重启请求均已完成的分支调用。这里不重复发送重启或写入命令。
    func schedulePostFlash(after original: VehicleSession, kind: WriteKind, profile: FirmwareProfile) {
        cancelPostFlash(clear: true)
        let target = PostFlashTarget(kind: kind, profile: profile)
        let started = Date()
        let screen = ScreenAwake()
        updatePostFlash(.pending, "已传输，等待仪表重启。约 45 秒后自动核对 \(target.board) 版本，请保持供电。")
        postFlashTask = Task { [weak self] in
            defer { screen.release() }
            do { try await Task.sleep(nanoseconds: 45_000_000_000) } catch { return }
            guard let self, !Task.isCancelled else { return }
            defer { if !Task.isCancelled { self.postFlashTask = nil } }
            // iOS 可能在后台暂停了任务。恢复前台时不启动过期的蓝牙操作。
            guard (0...90).contains(Date().timeIntervalSince(started)),
                  self.isOperationIdle, !self.scanning, !self.showScanSheet,
                  self.confirm == nil, self.tftHotspotRecovery == nil, !self.awaitingThemeRetry else {
                self.updatePostFlash(.unverified, "核对已超时或有其他操作，请手动确认 \(target.board) 版本。")
                return
            }

            self.busy = true
            defer { self.busy = false }
            var session = PostFlashSession(original: original)
            if self.connectedDeviceID == nil {
                guard await self.reconnectForVerification(&session) else { return }
            }
            guard !Task.isCancelled else { return }
            guard self.vehicleSession == session.expected else {
                self.updatePostFlash(.unverified, "车辆或认证会话已变更，已停止自动核对。")
                return
            }
            await self.readPostFlashVersion(target, session: session.expected)
        }
    }

    private func reconnectForVerification(_ session: inout PostFlashSession) async -> Bool {
        let original = session.original
        guard bluetoothState == .poweredOn, lastDeviceID == original.deviceID,
              !lastDeviceName.isEmpty, savedKeyForVerification(original) != nil else {
            updatePostFlash(.unverified, "无法自动重连。请检查蓝牙和本机配对记录，手动连接原车核对版本。")
            return false
        }

        // 只发起一次定向直连，不扫描、不配对。取消或超时须结束仍在等待的系统连接。
        updatePostFlash(.pending, "正在重连原车，等待仪表返回身份…")
        connectedDeviceID = original.deviceID
        client.connectKnown(id: original.deviceID, name: lastDeviceName)
        let started = Date()
        defer {
            if connectedDeviceID == original.deviceID && !connected { client.disconnect() }
        }
        while connectedDeviceID == original.deviceID && !connected && (0..<20).contains(Date().timeIntervalSince(started)) {
            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return false }
        }
        guard !Task.isCancelled else { return false }
        guard connected, let deviceID = connectedDeviceID, let identity,
              (0...20).contains(Date().timeIntervalSince(started)) else {
            updatePostFlash(.unverified, "未能重连仪表，请确认已重启并手动连接核对版本。")
            return false
        }
        let observed = VehicleSession(deviceID: deviceID, serial: identity.serial, generation: connectionGeneration)
        guard session.acceptReconnect(observed) else {
            updatePostFlash(.unverified, "重连身份与刷写会话不符，已停止自动核对。")
            if deviceID == original.deviceID { client.disconnect() }
            return false
        }
        guard identity.savedKey, let key = savedKeyForVerification(original) else {
            updatePostFlash(.unverified, "未找到原车可用的配对记录，请手动认证后核对版本。")
            return false
        }
        updatePostFlash(.pending, "正在使用原车已保存的配对记录认证…")
        do {
            try await client.login(key: key)
            // onAuthenticated 由主队列异步投递，等它确认新会话，不能直接沿用旧认证状态。
            for _ in 0..<10 where vehicleSession == nil && connectedDeviceID == deviceID {
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            return true
        } catch {
            if !Task.isCancelled { updatePostFlash(.unverified, "原车认证未完成，请手动认证并核对版本。") }
            return false
        }
    }

    private func savedKeyForVerification(_ original: VehicleSession) -> [UInt8]? {
        guard let record = savedKeys.first(where: { $0.id == original.deviceID }),
              !record.legacy, record.serial == original.serial,
              record.key == keyStore.load(for: original.deviceID) else { return nil }
        return record.key
    }

    private func readPostFlashVersion(_ target: PostFlashTarget, session: VehicleSession) async {
        updatePostFlash(.pending, "正在回读 \(target.board) 版本…")
        for probe in target.probes {
            guard !Task.isCancelled, vehicleSession == session else { break }
            let reply = try? await client.sendDiagnostic(
                probe.request, session: session, expectedConnection: session.generation, timeout: 2.5,
                matches: { probe.version(in: $0) != nil })
            guard !Task.isCancelled, vehicleSession == session else { break }
            if let reply, let raw = probe.version(in: reply) {
                let result = target.result(raw: raw, probe: probe)
                updatePostFlash(result.outcome, result.message)
                return
            }
        }
        guard !Task.isCancelled else { return }
        updatePostFlash(.unverified, "未读到有效的 \(target.board) 版本。请确认仪表已重启并手动核对。")
    }

    private func updatePostFlash(_ outcome: PostFlashStatus.Outcome, _ message: String) {
        postFlash = PostFlashStatus(outcome: outcome, message: message)
        if connected {
            switch outcome {
            case .pending: status = "传输完成，等待刷后版本核对。"
            case .match: status = "回读版本与所选固件相符。"
            case .mismatch: status = "回读版本与所选固件不符，请检查。"
            case .unverified: status = "未能确认刷后版本，请手动核对。"
            }
        }
        appendLog("[刷后核对] \(message)")
    }
}
