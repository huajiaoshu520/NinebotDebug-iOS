import Foundation

struct BatteryProfileState: Equatable {
    private(set) var session: VehicleSession?
    private(set) var current: BfgProfile?
    private(set) var selected: BfgProfile?
    private(set) var backup: BfgProfile?
    var activity: String?

    static func canWrite(_ session: VehicleSession) -> Bool {
        let serial = VehicleModelCatalog.normalize(session.serial)
        return !serial.isEmpty && !serial.hasPrefix("N")
    }

    mutating func record(_ profile: BfgProfile, for session: VehicleSession) {
        if self.session != session {
            self = BatteryProfileState()
            self.session = session
        }
        current = profile
        selected = profile
    }

    mutating func invalidateReading() {
        current = nil
        selected = nil
    }

    mutating func select(voltage: Int) {
        guard let selected, let code = BfgProfile.voltages.firstIndex(of: voltage),
              let profile = BfgProfile(raw: (selected.raw & 0xF0) | UInt8(code)) else { return }
        select(voltage: voltage, capacityMAh: profile.capacityMAh)
    }

    mutating func select(capacityMAh: Int) {
        guard let voltage = selected?.voltage else { return }
        select(voltage: voltage, capacityMAh: capacityMAh)
    }

    private mutating func select(voltage: Int, capacityMAh: Int) {
        if let current, current.voltage == voltage, current.capacityMAh == capacityMAh {
            selected = current
        } else if let choice = BfgProfile.options(voltage: voltage).first(where: { $0.capacityMAh == capacityMAh }) {
            selected = choice
        }
    }

    func target(for session: VehicleSession, restore: Bool) -> BfgProfile? {
        guard session == self.session, Self.canWrite(session), let current,
              let target = restore ? backup : selected, target != current else { return nil }
        return target
    }

    // 在真正发送前比对新读数。后续读取和重复修改不得覆盖本次连接的第一份备份。
    mutating func prepareWrite(actual: BfgProfile, session: VehicleSession, connection: UUID) throws {
        guard self.session == session, Self.canWrite(session), session.generation == connection else {
            throw BLEError.message("车辆或连接已改变。请重新读取电池档位。")
        }
        guard current == actual else {
            record(actual, for: session)
            throw BLEError.message("车辆上的电池档位已变为 \(actual.label)。请核对后重新选择。")
        }
        if backup == nil { backup = actual }
        invalidateReading()
    }

    mutating func verify(_ readback: BfgProfile, target: BfgProfile, session: VehicleSession, connection: UUID) throws {
        guard self.session == session, session.generation == connection else {
            throw BLEError.message("车辆或连接已改变，无法确认写入结果。")
        }
        record(readback, for: session)
        guard readback == target else {
            throw BLEError.message("目标为 \(target.label)，实际回读为 \(readback.label)。请核对车辆是否支持该档位。")
        }
    }
}
