import Foundation
import SwiftUI

/// 对应上游 LightingProtocol：DIS v601 独立的 P 档灯 / 行车灯设置（索引 F1）。
enum LightingProtocol {
    static let boardId = 0x01
    static let btId = 0x3E
    static let command = 0x70
    static let ackCommand = 0x71
    static let index = 0xF1
    static let marker = 0xA5
    static let legacyVersion = 2
    static let version = 4

    static let parking = 0
    static let running = 1

    static let solid = 0
    static let strobe = 1
    static let breathing = 2
    static let alternating = 3
    static let rainbow = 4
    static let minStrobeHz = 1
    static let maxStrobeHz = 10
    static let defaultStrobeHz = 4

    struct State: Equatable {
        var zone: Int
        var mode: Int
        var red: Int
        var green: Int
        var blue: Int
        var secondRed = 0
        var secondGreen = 215
        var secondBlue = 255
        var strobeHz = LightingProtocol.defaultStrobeHz

        var color: Color { Color(red: Double(red)/255, green: Double(green)/255, blue: Double(blue)/255) }
        var secondColor: Color {
            Color(red: Double(secondRed)/255, green: Double(secondGreen)/255, blue: Double(secondBlue)/255)
        }
    }

    struct Settings {
        var parking: State
        var running: State
        var protocolVersion = LightingProtocol.legacyVersion

        func state(_ zone: Int) -> State { zone == LightingProtocol.parking ? parking : running }
        func with(_ replacement: State) -> Settings {
            replacement.zone == LightingProtocol.parking
                ? Settings(parking: replacement, running: running, protocolVersion: protocolVersion)
                : Settings(parking: parking, running: replacement, protocolVersion: protocolVersion)
        }

        func merging(_ edits: Settings, editedZones: Set<Int>) throws -> Settings {
            guard protocolVersion == edits.protocolVersion else {
                throw BLEError.message("灯效协议版本已改变，请重新读取灯效后再写入")
            }
            guard editedZones.isSubset(of: [LightingProtocol.parking, LightingProtocol.running]) else {
                throw BLEError.message("灯效区域无效")
            }
            return Settings(
                parking: editedZones.contains(LightingProtocol.parking) ? edits.parking : parking,
                running: editedZones.contains(LightingProtocol.running) ? edits.running : running,
                protocolVersion: protocolVersion
            )
        }
    }

    static func defaultState(_ zone: Int) -> State {
        zone == parking
            ? State(zone: zone, mode: breathing, red: 255, green: 105, blue: 180)
            : State(zone: zone, mode: solid, red: 135, green: 206, blue: 250,
                    secondRed: 255, secondGreen: 79, secondBlue: 216)
    }

    static var defaults: Settings {
        Settings(parking: defaultState(parking), running: defaultState(running))
    }

    static func setRequest(_ settings: Settings) throws -> Data {
        let modern = settings.protocolVersion == version
        guard modern || settings.protocolVersion == legacyVersion,
              settings.parking.zone == parking, settings.running.zone == running else {
            throw BLEError.message("灯效设置或协议版本无效")
        }
        let parking = try encode(settings.parking, modern: modern)
        let running = try encode(settings.running, modern: modern)
        return frame([UInt8(settings.protocolVersion)] + parking + running + [UInt8(marker)])
    }

    static func readRequest() -> Data { frame([]) }
    static func resetRequest(protocolVersion: Int = legacyVersion) -> Data {
        frame([UInt8](repeating: 0, count: protocolVersion == version ? 16 : 10))
    }

    static func isReply(_ value: Data, protocolVersion: Int? = nil) -> Bool {
        guard value.count >= 8, value.count == value.u8(2) + 7,
              value.u8(0) == 0x5A, value.u8(1) == 0xA5,
              value.u8(3) == boardId, value.u8(4) == btId,
              value.u8(5) == ackCommand, value.u8(6) == index,
              value.u8(value.count - 1) == marker else { return false }
        let replyVersion = value.u8(7)
        guard protocolVersion == nil || protocolVersion == replyVersion else { return false }
        switch replyVersion {
        case legacyVersion:
            return value.count == 17 && value.u8(8) <= breathing && value.u8(12) <= breathing
        case version:
            return value.count == 23 && isPackedModeValid(value.u8(8)) && isPackedModeValid(value.u8(15))
        default:
            return false
        }
    }

    static func settings(from value: Data) throws -> Settings {
        guard isReply(value) else { throw BLEError.message("灯效应答格式或版本无效") }
        let replyVersion = value.u8(7)
        let modern = replyVersion == version
        return Settings(
            parking: decode(value, zone: parking, offset: 8, modern: modern),
            running: decode(value, zone: running, offset: modern ? 15 : 12, modern: modern),
            protocolVersion: replyVersion
        )
    }

    static func zoneName(_ zone: Int) -> String { zone == parking ? "P 档灯" : "行车灯" }
    static func modeName(_ mode: Int) -> String {
        ["单色", "爆闪", "呼吸", "双色交替", "彩虹"][max(solid, min(rainbow, mode))]
    }
    static func packMode(_ mode: Int, _ strobeHz: Int) throws -> Int {
        guard (solid...rainbow).contains(mode), (minStrobeHz...maxStrobeHz).contains(strobeHz) else {
            throw BLEError.message("灯效模式或爆闪频率无效")
        }
        return mode | ((strobeHz - minStrobeHz) << 3)
    }

    static func unpackMode(_ packed: Int) -> Int { packed & 7 }
    static func unpackStrobeHz(_ packed: Int) -> Int { ((packed >> 3) & 15) + minStrobeHz }
    static func isPackedModeValid(_ packed: Int) -> Bool {
        packed & 0x80 == 0 && unpackMode(packed) <= rainbow && unpackStrobeHz(packed) <= maxStrobeHz
    }

    private static func encode(_ state: State, modern: Bool) throws -> [UInt8] {
        var mode = state.mode
        var channels = [state.red, state.green, state.blue]
        if modern {
            mode = try packMode(mode, state.strobeHz)
            channels += [state.secondRed, state.secondGreen, state.secondBlue]
        } else if !(solid...breathing).contains(mode) {
            throw BLEError.message("当前灯效固件不支持该模式")
        }
        guard channels.allSatisfy({ (0...255).contains($0) }) else {
            throw BLEError.message("颜色须为 0 到 255")
        }
        return [UInt8(mode)] + channels.map(UInt8.init)
    }

    private static func decode(_ value: Data, zone: Int, offset: Int, modern: Bool) -> State {
        var state = defaultState(zone)
        let mode = value.u8(offset)
        state.mode = modern ? unpackMode(mode) : mode
        state.red = value.u8(offset + 1)
        state.green = value.u8(offset + 2)
        state.blue = value.u8(offset + 3)
        if modern {
            state.secondRed = value.u8(offset + 4)
            state.secondGreen = value.u8(offset + 5)
            state.secondBlue = value.u8(offset + 6)
            state.strobeHz = unpackStrobeHz(mode)
        }
        return state
    }

    static func frame(_ payload: [UInt8]) -> Data {
        Data([0x5A, 0xA5, UInt8(payload.count & 0xFF), UInt8(btId), UInt8(boardId), UInt8(command), UInt8(index)] + payload)
    }
}

/// 对应上游 PBreathProtocol：P 档呼吸灯颜色（索引 F0）。
enum PBreathe {
    static let index = 0xF0
    static let defaultRed = 0xFF
    static let defaultGreen = 0x69
    static let defaultBlue = 0xB4

    static func setRequest(red: Int, green: Int, blue: Int) -> Data {
        frame([UInt8(red & 0xFF), UInt8(green & 0xFF), UInt8(blue & 0xFF), 0xA5])
    }

    static func resetRequest() -> Data { frame([0, 0, 0, 0]) }
    static func readRequest() -> Data { frame([]) }

    static func isReply(_ value: Data) -> Bool {
        value.count == 11
            && value.u8(0) == 0x5A && value.u8(1) == 0xA5 && value.u8(2) == 4
            && value.u8(3) == LightingProtocol.boardId && value.u8(4) == LightingProtocol.btId
            && value.u8(5) == LightingProtocol.ackCommand && value.u8(6) == index
            && value.u8(10) == 0xA5
    }

    static func color(from value: Data) throws -> (Int, Int, Int) {
        guard isReply(value) else { throw BLEError.message("P 档呼吸灯应答格式无效") }
        return (value.u8(7), value.u8(8), value.u8(9))
    }

    private static func frame(_ payload: [UInt8]) -> Data {
        Data([0x5A, 0xA5, UInt8(payload.count & 0xFF), UInt8(LightingProtocol.btId),
              UInt8(LightingProtocol.boardId), UInt8(LightingProtocol.command), UInt8(index)] + payload)
    }
}

/// 对应上游 DisplayCapProtocol，DIS v601 的 F7 表显设置。
enum DisplayCap {
    private static let index: UInt8 = 0xF7
    private static let version: UInt8 = 2
    private static let limitKmh = 25

    static func readRequest() -> Data { frame([]) }

    static func setRequest(_ enabled: Bool) -> Data {
        frame([version, enabled ? 1 : 0, UInt8(LightingProtocol.marker)])
    }

    static func isReply(_ value: Data) -> Bool {
        value.count == 10 && value.u8(0) == 0x5A && value.u8(1) == 0xA5
            && value.u8(2) == 3 && value.u8(3) == LightingProtocol.boardId
            && value.u8(4) == LightingProtocol.btId && value.u8(5) == LightingProtocol.ackCommand
            && value.u8(6) == Int(index) && value.u8(7) == Int(version)
            && value.u8(8) <= 1 && value.u8(9) == limitKmh
    }

    static func enabled(from value: Data) throws -> Bool {
        guard isReply(value) else { throw BLEError.message("仪表显示修复回执无效") }
        return value.u8(8) == 1
    }

    private static func frame(_ payload: [UInt8]) -> Data {
        Data([0x5A, 0xA5, UInt8(payload.count), UInt8(LightingProtocol.btId),
              UInt8(LightingProtocol.boardId), UInt8(LightingProtocol.command), index] + payload)
    }
}

/// 对应上游 PowerDiagnosticProtocol：只读 F4 功率快照。
enum PowerDiagnostic {
    static let index = 0xF4
    static let normalizedValid = 1
    static let rawValid = 2
    static let divisorValid = 4

    struct Sample {
        let status: Int
        let normalized: Int
        let raw: Int
        let divisor: Int
        let tick: Int64

        var hasNormalized: Bool { status & PowerDiagnostic.normalizedValid != 0 }
        var hasRaw: Bool { status & PowerDiagnostic.rawValid != 0 }
        var hasDivisor: Bool { status & PowerDiagnostic.divisorValid != 0 }
    }

    static func readRequest() -> Data {
        Data([0x5A, 0xA5, 0, 0x3E, 1, 0x70, UInt8(index)])
    }

    static func isReply(_ value: Data) -> Bool {
        guard value.count == 20,
              value.u8(0) == 0x5A, value.u8(1) == 0xA5, value.u8(2) == 13,
              value.u8(3) == 1, value.u8(4) == 0x3E, value.u8(5) == 0x71, value.u8(6) == index,
              value.u8(7) == 1, value.u8(19) == 0xA5 else { return false }
        let flags = value.u8(8)
        if flags & ~7 != 0 { return false }
        if flags & normalizedValid == 0 { return true }
        return flags & (rawValid | divisorValid) == (rawValid | divisorValid) && signed16(value, 13) > 0
    }

    static func sample(from value: Data) throws -> Sample {
        guard isReply(value) else { throw BLEError.message("F4 功率应答格式无效") }
        let tick = Int64(value.u8(15)) | (Int64(value.u8(16)) << 8)
            | (Int64(value.u8(17)) << 16) | (Int64(value.u8(18)) << 24)
        return Sample(status: value.u8(8), normalized: signed16(value, 9),
                      raw: signed16(value, 11), divisor: signed16(value, 13), tick: tick)
    }

    private static func signed16(_ value: Data, _ offset: Int) -> Int {
        Int(Int16(bitPattern: UInt16(value.u8(offset) | (value.u8(offset + 1) << 8))))
    }
}

/// 对应上游 PowerPeakProtocol：F5 上电以来的正向原始峰值 + 独立行车灯规则。
enum PowerPeak {
    static let index = 0xF5
    static let legacyVersion = 1
    static let version = 3
    static let rawValid = 1, peakValid = 2, thresholdMet = 4, sampled = 8

    struct Settings {
        var enabled: Bool
        var thresholdPercent: Int
        var red: Int
        var green: Int
        var blue: Int
        var mode = LightingProtocol.strobe
        var secondRed = 0
        var secondGreen = 215
        var secondBlue = 255
        var strobeHz = LightingProtocol.defaultStrobeHz
        var protocolVersion = PowerPeak.legacyVersion

        var color: Color { Color(red: Double(red)/255, green: Double(green)/255, blue: Double(blue)/255) }
        var secondColor: Color {
            Color(red: Double(secondRed)/255, green: Double(secondGreen)/255, blue: Double(secondBlue)/255)
        }
        static let `default` = Settings(enabled: false, thresholdPercent: 75, red: 255, green: 105, blue: 180)
    }

    struct Snapshot {
        let settings: Settings
        let flags: Int
        let raw: Int
        let peak: Int
        let percent: Int
        let tick: Int64

        var protocolVersion: Int { settings.protocolVersion }
        var hasRaw: Bool { flags & PowerPeak.rawValid != 0 }
        var hasPeak: Bool { flags & PowerPeak.peakValid != 0 }
        var isSampled: Bool { flags & PowerPeak.sampled != 0 }
        var isThresholdMet: Bool { flags & PowerPeak.thresholdMet != 0 }
        var hasPercent: Bool { hasRaw && hasPeak && raw >= 0 }
    }

    static func readRequest() -> Data { frame([]) }
    static func clearPeakRequest() -> Data { frame([UInt8](repeating: 0, count: 8)) }

    static func setRequest(_ value: Settings) throws -> Data {
        let modern = value.protocolVersion == version
        guard modern || value.protocolVersion == legacyVersion else {
            throw BLEError.message("功率峰值灯协议版本无效")
        }
        guard (0...100).contains(value.thresholdPercent) else { throw BLEError.message("阈值须为 0 到 100") }
        let primary = [value.red, value.green, value.blue]
        let secondary = modern ? [value.secondRed, value.secondGreen, value.secondBlue] : []
        guard (primary + secondary).allSatisfy({ (0...255).contains($0) }) else {
            throw BLEError.message("颜色须为 0 到 255")
        }
        var payload = [UInt8(value.protocolVersion), value.enabled ? 1 : 0, UInt8(value.thresholdPercent)]
        if modern { payload.append(UInt8(try LightingProtocol.packMode(value.mode, value.strobeHz))) }
        payload += primary.map(UInt8.init)
        payload += modern ? secondary.map(UInt8.init) : [0]
        payload.append(0xA5)
        return frame(payload)
    }

    static func isReply(_ value: Data, protocolVersion: Int? = nil) -> Bool {
        guard value.count >= 8, value.count == value.u8(2) + 7,
              value.u8(0) == 0x5A, value.u8(1) == 0xA5,
              value.u8(3) == 1, value.u8(4) == 0x3E, value.u8(5) == 0x71, value.u8(6) == index,
              value.u8(value.count - 1) == 0xA5 else { return false }
        let replyVersion = value.u8(7)
        guard protocolVersion == nil || protocolVersion == replyVersion else { return false }
        let flagsOffset: Int
        switch replyVersion {
        case legacyVersion:
            guard value.count == 24 else { return false }
            flagsOffset = 13
        case version:
            guard value.count == 28, LightingProtocol.isPackedModeValid(value.u8(10)) else { return false }
            flagsOffset = 17
        default:
            return false
        }
        let flags = value.u8(flagsOffset)
        let raw = signed16(value, flagsOffset + 1)
        let peak = unsigned16(value, flagsOffset + 3)
        let percent = value.u8(flagsOffset + 5)
        guard value.u8(8) <= 1, value.u8(9) <= 100, flags & ~15 == 0, percent <= 100 else { return false }
        if (flags & peakValid != 0) != (peak > 0) || peak > 32767 { return false }
        if flags & sampled == 0 && (flags != 0 || raw != 0 || peak != 0 || percent != 0
                                    || uint32(value, flagsOffset + 6) != 0) {
            return false
        }
        if flags & rawValid == 0 && raw != 0 { return false }
        if flags & rawValid != 0 && raw > peak { return false }
        let expected = (flags & rawValid != 0 && raw > 0 && peak > 0) ? raw * 100 / peak : 0
        if percent != expected { return false }
        let met = value.u8(8) == 1 && flags & rawValid != 0 && raw > 0 && peak > 0
            && raw * 100 > value.u8(9) * peak
        return (flags & thresholdMet != 0) == met
    }

    static func snapshot(from value: Data) throws -> Snapshot {
        guard isReply(value) else { throw BLEError.message("F5 功率峰值回执格式无效") }
        let replyVersion = value.u8(7)
        let modern = replyVersion == version
        let rgbOffset = modern ? 11 : 10
        let flagsOffset = modern ? 17 : 13
        var settings = Settings(enabled: value.u8(8) == 1, thresholdPercent: value.u8(9),
                                red: value.u8(rgbOffset), green: value.u8(rgbOffset + 1), blue: value.u8(rgbOffset + 2),
                                protocolVersion: replyVersion)
        if modern {
            let packed = value.u8(10)
            settings.mode = LightingProtocol.unpackMode(packed)
            settings.secondRed = value.u8(14)
            settings.secondGreen = value.u8(15)
            settings.secondBlue = value.u8(16)
            settings.strobeHz = LightingProtocol.unpackStrobeHz(packed)
        }
        return Snapshot(settings: settings, flags: value.u8(flagsOffset),
                        raw: signed16(value, flagsOffset + 1), peak: unsigned16(value, flagsOffset + 3),
                        percent: value.u8(flagsOffset + 5), tick: uint32(value, flagsOffset + 6))
    }

    private static func frame(_ payload: [UInt8]) -> Data {
        Data([0x5A, 0xA5, UInt8(payload.count & 0xFF), 0x3E, 1, 0x70, UInt8(index)] + payload)
    }

    private static func unsigned16(_ value: Data, _ offset: Int) -> Int {
        value.u8(offset) | (value.u8(offset + 1) << 8)
    }

    private static func signed16(_ value: Data, _ offset: Int) -> Int {
        Int(Int16(bitPattern: UInt16(unsigned16(value, offset))))
    }

    private static func uint32(_ value: Data, _ offset: Int) -> Int64 {
        Int64(value.u8(offset)) | (Int64(value.u8(offset + 1)) << 8)
            | (Int64(value.u8(offset + 2)) << 16) | (Int64(value.u8(offset + 3)) << 24)
    }
}
