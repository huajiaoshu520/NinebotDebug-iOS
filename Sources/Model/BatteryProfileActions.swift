import Foundation

extension AppModel {
    func readBatteryProfile() {
        guard let session = vehicleSession else { return }
        performBatteryOperation("正在读取电池档位…", session: session) {
            self.batteryProfile.invalidateReading()
            let profile = try await self.fetchBatteryProfile(session, connection: session.generation)
            guard self.vehicleSession == session else { throw CancellationError() }
            self.batteryProfile.record(profile, for: session)
            return "当前电池档位为 \(profile.label)"
        }
    }

    func requestBatteryProfileWrite(restore: Bool) {
        guard isOperationIdle, selfTestOK == true, let session = vehicleSession,
              let current = batteryProfile.current,
              let target = batteryProfile.target(for: session, restore: restore) else { return }
        let action = restore ? "恢复" : "写入"
        let selection = batteryProfile
        confirm = ConfirmState(
            title: "\(action)电池容量档",
            message: "车辆 \(session.serial)\n当前 \(current.label)\n目标 \(target.label)\n\n"
                + "请核对电池铭牌的标称电压和容量。设置不符会影响电量、续航和充电指示。备份仅在本次连接内有效。",
            confirmLabel: "确认\(action)",
            destructive: true,
            onConfirm: { [weak self] in
                guard let self else { return }
                guard self.vehicleSession == session, self.isOperationIdle, self.selfTestOK == true,
                      self.batteryProfile == selection else {
                    self.alert = AlertState(title: "未\(action)电池档位", message: "连接、档位或操作状态已改变。请重新读取并确认。")
                    return
                }
                self.performBatteryOperation("正在核对车辆电量和原档位…", session: session) {
                    try await self.applyBatteryProfile(target, session: session)
                    return "电池档位已\(action)并回读确认，当前为 \(target.label)"
                }
            }
        )
    }

    private func performBatteryOperation(
        _ activity: String, session: VehicleSession, operation: @escaping @MainActor () async throws -> String
    ) {
        guard vehicleSession == session, isOperationIdle else { return }
        busy = true
        batteryProfile.activity = activity
        Task {
            defer {
                batteryProfile.activity = nil
                busy = false
            }
            guard vehicleSession == session else { return }
            do {
                let result = try await operation()
                guard vehicleSession == session else { return }
                status = result
                appendLog("[BFG] \(result)")
            } catch {
                guard vehicleSession == session else { return }
                status = error.localizedDescription
                appendLog("[BFG] \(status)")
                alert = AlertState(title: "电池档位操作未完成", message: status)
            }
        }
    }

    private func fetchBatteryProfile(_ session: VehicleSession, connection: UUID) async throws -> BfgProfile {
        guard vehicleSession == session else { throw CancellationError() }
        let reply = try await client.sendDiagnostic(
            BfgProfileProtocol.readRequest, session: session, expectedConnection: connection,
            matches: BfgProfileProtocol.matchesRead
        )
        guard vehicleSession == session else { throw CancellationError() }
        return try BfgProfileProtocol.decode(reply)
    }

    private func applyBatteryProfile(_ target: BfgProfile, session: VehicleSession) async throws {
        guard vehicleSession == session else { throw CancellationError() }
        let reading = try await client.readVehicleBattery(for: session.deviceID, expectedConnection: session.generation)
        let percentage: Int
        do {
            percentage = try FirmwareWriteBattery.checkedPercentage(reading.percentage)
        } catch FirmwareWriteBattery.CheckError.tooLow(let percent) {
            throw BLEError.message("车辆电量为 \(percent)%，请充电至高于 \(FirmwareWriteBattery.cutoff)% 后再设置电池档位。")
        } catch {
            throw BLEError.message("无法确认车辆电量，未写入电池档位。")
        }
        let connection = reading.connection
        let actual = try await fetchBatteryProfile(session, connection: connection)
        guard vehicleSession == session else { throw CancellationError() }
        try batteryProfile.prepareWrite(actual: actual, session: session, connection: connection)
        appendLog("[BFG] 电量 \(percentage)%，原档位 \(actual.label)，目标 \(target.label)")
        batteryProfile.activity = "正在写入电池档位…"
        do {
            _ = try await client.sendDiagnostic(
                BfgProfileProtocol.writeRequest(target), session: session, expectedConnection: connection,
                matches: BfgProfileProtocol.matchesWrite
            )
        } catch {
            guard vehicleSession == session else { throw CancellationError() }
            appendLog("[BFG] 写入回执未确认，仅读取当前档位。\(error.localizedDescription)")
        }

        // 丢失应答也只能回读，不重复发送写入。计量模块更新可能晚于写入应答。
        guard vehicleSession == session else { throw CancellationError() }
        batteryProfile.activity = "正在回读电池档位…"
        let readback: BfgProfile
        do {
            try await Task.sleep(nanoseconds: 150_000_000)
            var observed = try await fetchBatteryProfile(session, connection: connection)
            // 慢速计量模块可能延迟应用设置，等待读回新值期间绝不重发写入。
            for delay in [500, 1750] {
                guard observed == actual, observed != target else { break }
                try await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000)
                observed = try await fetchBatteryProfile(session, connection: connection)
            }
            readback = observed
        } catch {
            throw BLEError.message("未能回读确认电池档位。请重新读取当前值，核对后再操作。\(error.localizedDescription)")
        }
        guard vehicleSession == session else { throw CancellationError() }
        try batteryProfile.verify(readback, target: target, session: session, connection: connection)
    }
}
