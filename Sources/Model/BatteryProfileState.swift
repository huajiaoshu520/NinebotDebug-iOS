import Foundation

struct BatteryProfileState: Equatable {
    private(set) var session: VehicleSession?
    private(set) var current: BfgProfile?
    private(set) var selected: BfgProfile?
    private(set) var backup: BfgProfile?
    private(set) var readings = BfgReadings()
    var activity: String?

    var mode: BfgReadings.Mode { readings.mode(for: current) }

    static func canWrite(_ session: VehicleSession) -> Bool {
        let serial = VehicleModelCatalog.normalize(session.serial)
        return !serial.isEmpty && !serial.hasPrefix("N")
    }

    mutating func record(_ profile: BfgProfile, readings: BfgReadings, for session: VehicleSession) {
        if self.session != session {
            self = BatteryProfileState()
            self.session = session
        }
        self.readings = readings
        current = profile
        selected = profile
    }

    mutating func invalidateReading() {
        readings = BfgReadings()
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
        guard session == self.session, Self.canWrite(session), mode != .unknown, let current,
              let target = restore ? backup : selected, target != current else { return nil }
        return target
    }

    // 在真正发送前比对新读数。后续读取和重复修改不得覆盖本次连接的第一份备份。
    mutating func prepareWrite(actual: BfgProfile, soc: Int?, session: VehicleSession, connection: UUID) throws {
        guard self.session == session, Self.canWrite(session), session.generation == connection else {
            throw BLEError.message("车辆或连接已改变。请重新读取电池档位。")
        }
        guard mode != .unknown else {
            throw BLEError.message("通信状态未验证，请重新读取电池档位。")
        }
        readings.values[.soc] = soc
        guard let percentage = readings.soc else {
            throw BLEError.message("无法确认计量模块电量，请重新读取电池档位。")
        }
        guard percentage > FirmwareWriteBattery.cutoff else {
            throw BLEError.message("计量模块电量为 \(percentage)%，请充电至高于 \(FirmwareWriteBattery.cutoff)% 后再设置电池档位。")
        }
        guard current == actual else {
            // 档位意外改变时，先前读数不能用来确认新档位的通信状态。
            record(actual, readings: BfgReadings(), for: session)
            throw BLEError.message("车辆上的电池档位已变为 \(actual.label)。请核对后重新选择。")
        }
        if backup == nil { backup = actual }
        invalidateReading()
    }

    mutating func verify(_ readback: BfgProfile, target: BfgProfile, readings: BfgReadings,
                         session: VehicleSession, connection: UUID) throws {
        guard self.session == session, session.generation == connection else {
            throw BLEError.message("车辆或连接已改变，无法确认写入结果。")
        }
        record(readback, readings: readings, for: session)
        guard readback == target else {
            throw BLEError.message("目标为 \(target.label)，实际回读为 \(readback.label)。请核对车辆是否支持该档位。")
        }
    }
}

/// 将当前值、目标和本次连接一起固定，确认后不可切换档位或改为恢复。
struct BatteryProfileConfirmation: Identifiable {
    static let waitSeconds = 3
    let id = UUID()
    let selection: BatteryProfileState
    let session: VehicleSession
    let current: BfgProfile
    let target: BfgProfile
    let restore: Bool

    init?(_ selection: BatteryProfileState, session: VehicleSession, restore: Bool) {
        guard let current = selection.current, let target = selection.target(for: session, restore: restore) else { return nil }
        self.selection = selection
        self.session = session
        self.current = current
        self.target = target
        self.restore = restore
    }

    var action: String { restore ? "恢复" : "写入" }
}
