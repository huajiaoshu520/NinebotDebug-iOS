import Foundation

/// 蓝牙设备、认证序列号和本次连接必须同时匹配。
struct VehicleSession: Hashable {
    let deviceID: UUID
    let serial: String
    let generation: UUID
}

/// 只在本次运行内记住一次成功写入。重复认证和切换车辆都不能触发写入。
struct DisplayRestore {
    private var pending: VehicleSession?

    mutating func schedule(after session: VehicleSession, wasEnabled: Bool) -> Bool {
        pending = wasEnabled && session.serial.hasPrefix("0WDA") ? session : nil
        return pending != nil
    }

    func ready(for session: VehicleSession) -> Bool {
        guard let pending else { return false }
        return pending.deviceID == session.deviceID && pending.serial == session.serial
            && pending.generation != session.generation
    }

    mutating func consume(for session: VehicleSession) -> Bool {
        guard ready(for: session) else { return false }
        pending = nil
        return true
    }
}
