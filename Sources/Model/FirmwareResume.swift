import Foundation

/// 仅作本地提醒。起始包由仪表应答决定，不能从上次界面百分比推算。
struct FirmwareResume: Codable, Equatable {
    let kind: WriteKind
    let profileName: String
    let transport: TftWriteTransport?
    let sha256: String
    private(set) var percent = 0

    init(kind: WriteKind, profile: FirmwareProfile, transport: TftWriteTransport?, sha256: String) {
        self.kind = kind
        profileName = profile.rawValue
        self.transport = transport
        self.sha256 = sha256
    }

    var profile: FirmwareProfile? { FirmwareProfile.restoring(profileName) }
    var isCustom: Bool { kind == .customDIS || kind == .customTFT }

    mutating func update(percent next: Int) -> Bool {
        // 完成校验才算写入完成。进度包括最后一批分包，但不能据此显示成功。
        let next = min(next, 99)
        guard next >= percent + 5 || (next == 99 && percent != 99) else { return false }
        percent = next
        return true
    }

    func matches(customDIS: CustomFirmware?, customTFT: CustomFirmware?) -> Bool {
        guard let profile, kind.isTFT == (transport != nil) else { return false }
        if isCustom {
            guard let file = kind.isTFT ? customTFT : customDIS else { return false }
            return file.sha256 == sha256 && sha256Hex(file.data) == sha256
        }
        return kind.bundledAsset(for: profile)?.sha256 == sha256
    }
}

struct FirmwareResumeStore {
    let defaults: UserDefaults

    private func key(_ serial: String) -> String? {
        let value = VehicleModelCatalog.normalize(serial)
        guard !value.isEmpty else { return nil }
        return "ninebot.resume.v1." + sha256Hex(Data(value.utf8))
    }

    func load(for serial: String) -> FirmwareResume? {
        guard let key = key(serial), let data = defaults.data(forKey: key),
              let record = try? JSONDecoder().decode(FirmwareResume.self, from: data),
              record.profile != nil, (0...99).contains(record.percent),
              record.kind.isTFT == (record.transport != nil) else { return nil }
        return record
    }

    func save(_ record: FirmwareResume, for serial: String) {
        guard let key = key(serial), let data = try? JSONEncoder().encode(record) else { return }
        defaults.set(data, forKey: key)
    }

    func remove(for serial: String) {
        if let key = key(serial) { defaults.removeObject(forKey: key) }
    }
}
