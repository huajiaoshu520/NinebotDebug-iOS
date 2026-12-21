import Foundation

extension AppModel {
    func readBatteryProfile() {
        guard let session = vehicleSession else { return }
        performBatteryOperation("正在读取电池档位…", session: session) {
            self.batteryProfile.invalidateReading()
            let profile = try await self.fetchBatteryProfile(session, connection: session.generation)
            let readings = try await self.readBatteryRegisters(BfgRegister.allCases, session: session)
            guard self.vehicleSession == session else { throw CancellationError() }
            self.batteryProfile.record(profile, readings: readings, for: session)
            return "当前档位 \(profile.label)，\(self.batteryProfile.mode.rawValue)"
        }
    }

    func confirmBatteryProfileWrite(_ request: BatteryProfileConfirmation) {
        let session = request.session
        guard vehicleSession == session, isOperationIdle, selfTestOK == true,
              batteryProfile == request.selection,
              batteryProfile.target(for: session, restore: request.restore) == request.target else {
            alert = AlertState(title: "未\(request.action)电池档位", message: "连接、档位或操作状态已改变。请重新读取并确认。")
            return
        }
        performBatteryOperation("正在核对车辆电量和原档位…", session: session) {
            try await self.applyBatteryProfile(request, session: session)
            return "电池档位已\(request.action)并回读确认，当前为 \(request.target.label)"
        }
    }

    /// 扩展寄存器可能不受支持。只允许同一认证会话继续，读取失败要清除旧值。
    private func readBatteryRegisters(_ registers: [BfgRegister], session: VehicleSession,
                                      updating previous: BfgReadings = BfgReadings()) async throws -> BfgReadings {
        var readings = previous
        for register in registers {
            guard vehicleSession == session else { throw CancellationError() }
            try Task.checkCancellation()
            let reply = try? await client.sendDiagnostic(
                register.request, session: session, expectedConnection: session.generation,
                timeout: register.timeout, matches: { register.value(in: $0) != nil }
            )
            guard vehicleSession == session else { throw CancellationError() }
            try Task.checkCancellation()
            readings.values[register] = reply.flatMap { register.value(in: $0) }
        }
        return readings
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

    private func applyBatteryProfile(_ request: BatteryProfileConfirmation, session: VehicleSession) async throws {
        let target = request.target
        guard vehicleSession == session else { throw CancellationError() }
        let refreshed = try await readBatteryRegisters([.soc], session: session)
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
        guard vehicleSession == session, selfTestOK == true,
              batteryProfile.current == request.current,
              batteryProfile.target(for: session, restore: request.restore) == target else {
            throw BLEError.message("车辆或档位已改变，请重新读取。")
        }
        let previous = batteryProfile.readings
        try batteryProfile.prepareWrite(actual: actual, soc: refreshed.soc, session: session, connection: connection)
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

        // 即使写入应答丢失也不重发，只回读确认。
        guard vehicleSession == session else { throw CancellationError() }
        batteryProfile.activity = "正在回读电池档位…"
        let readback = try await BatteryProfileReadback.poll(target: target) { attempt in
            guard self.vehicleSession == session else { throw CancellationError() }
            self.batteryProfile.activity = "正在回读电池档位（\(attempt)/4）…"
            return try await self.fetchBatteryProfile(session, connection: connection)
        }
        let readings = try await readBatteryRegisters([.soc, .capacity], session: session, updating: previous)
        guard vehicleSession == session else { throw CancellationError() }
        try batteryProfile.verify(readback, target: target, readings: readings, session: session, connection: connection)
    }
}

enum BatteryProfileReadback {
    @MainActor
    static func poll(target: BfgProfile, sleep: (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) },
                     read: (Int) async throws -> BfgProfile) async throws -> BfgProfile {
        for attempt in 1...4 {
            try await sleep(attempt == 1 ? 800_000_000 : 1_000_000_000)
            try Task.checkCancellation()
            do {
                let observed = try await read(attempt)
                if observed == target || attempt == 4 { return observed }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if attempt == 4 { break }
            }
        }
        throw BLEError.message("未能回读确认电池档位。请重新读取当前值，核对后再操作。")
    }
}
