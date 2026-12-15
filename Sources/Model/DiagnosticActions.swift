import Foundation

extension AppModel {
    func requestDiagnostic(_ frame: DiagnosticFrame) {
        guard let session = vehicleSession, isOperationIdle, selfTestOK == true else { return }
        diagnosticReply = ""
        diagnosticStatus = ""
        if frame.isWrite {
            confirm = ConfirmState(
                title: "确认写入单个寄存器",
                message: "车辆 \(session.serial)\n\(frame.address)\n\(Hex.spaced(frame.bytes))\n\n写错寄存器可能导致仪表异常或车辆无法正常使用。仅在车辆停稳并已确认寄存器用途和值时操作。",
                confirmLabel: "确认写入", destructive: true,
                onConfirm: { [weak self] in self?.runDiagnostic(frame, session: session) }
            )
        } else {
            runDiagnostic(frame, session: session)
        }
    }

    private func runDiagnostic(_ frame: DiagnosticFrame, session: VehicleSession) {
        guard vehicleSession == session, isOperationIdle, selfTestOK == true else { return }
        busy = true
        diagnosticStatus = frame.isWrite ? "正在检查车辆电量…" : "正在读取…"
        Task {
            defer { busy = false }
            do {
                guard vehicleSession == session else { return }
                if frame.isWrite {
                    let battery = try await client.readVehicleBattery(for: session.deviceID,
                                                                       expectedConnection: session.generation)
                    do {
                        _ = try FirmwareWriteBattery.checkedPercentage(battery.percentage)
                    } catch FirmwareWriteBattery.CheckError.tooLow(let percent) {
                        throw BLEError.message("车辆电量为 \(percent)%，请充电至高于 \(FirmwareWriteBattery.cutoff)% 后再写入寄存器。")
                    } catch {
                        throw BLEError.message("无法确认车辆电量，未写入寄存器。")
                    }
                    guard vehicleSession == session, selfTestOK == true else { return }
                    diagnosticStatus = "等待写入回应…"
                }
                let reply = try await client.sendDiagnostic(frame.bytes, session: session, matches: frame.matches)
                guard vehicleSession == session else { return }
                diagnosticReply = Hex.spaced(reply)
                diagnosticStatus = frame.isWrite ? "已收到回应，请回读核对。" : "读取完成"
                appendLog("[DBG] \(frame.address) 收到回应 \(reply.count) 字节")
            } catch {
                guard vehicleSession == session else { return }
                diagnosticStatus = error.localizedDescription
                appendLog("[DBG] \(frame.address) \(diagnosticStatus)")
                alert = AlertState(title: "调试操作未完成", message: diagnosticStatus)
            }
        }
    }
}
