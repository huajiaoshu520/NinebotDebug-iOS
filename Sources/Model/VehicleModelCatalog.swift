import Foundation

/// 可手动维护的车型表：BLE 广播名 / SN 前四位 → 车型名称。
enum VehicleModelCatalog {
    // ===== 手动维护区 =====
    private static let models: [(String, String)] = [
        ("2PDE", "MzMIX 2025"),
        ("2PDA", "MzMAX 2025"),
        ("0WDA", "MzMIX 2024"),
        ("2PDD", "Mz110"),
        ("2VDA", "MMAX110 Mk2"),
        ("2PDA", "MMAX2 110P"),
        ("1RDA", "MMAX2 110P"),
        ("1RDF", "MMAX2 110P EVA"),
        ("N4DE", "Dz110P"),
        ("N4DI", "Dz110P Mk2"),
        ("1PDB", "Kz110"),
        ("0KDK", "F2z110 MAX"),
        ("0MDA", "Cz90"),
        ("26DA", "Fz1 60"),
        ("N9DP", "Fz110"),
        ("N9DF", "F90M"),
        ("36DC", "FZ330"),
        ("36DB", "Fz3 110"),
        ("3QDB", "Fz5 110"),
        ("4LDA", "Mz3 30"),
        ("4LDB", "Mz3 30闪骑"),
        ("2HDC", "N3 70c"),
    ]
    // ===== 手动维护区结束 =====

    private static let grouped: [String: (code: String, names: [String])] = {
        var result: [String: (String, [String])] = [:]
        for (code, name) in models {
            let key = code.uppercased()
            if var existing = result[key] {
                if !existing.1.contains(name) { existing.1.append(name) }
                result[key] = existing
            } else {
                result[key] = (key, [name])
            }
        }
        return result
    }()

    struct Match {
        let code: String
        let displayName: String
    }

    static func normalize(_ value: String?) -> String {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    static func find(_ serial: String?) -> Match? {
        let value = normalize(serial)
        guard value.count >= 4 else { return nil }
        let code = String(value.prefix(4))
        guard let entry = grouped[code] else { return nil }
        return Match(code: entry.code, displayName: entry.names.joined(separator: " / "))
    }

    static func displayName(_ serial: String?) -> String? {
        find(serial)?.displayName
    }

    static func isF90mSerial(_ serial: String?) -> Bool {
        find(serial)?.code == "N9DF"
    }

    /// 仅用于界面和日志，蓝牙连接与身份核对仍使用原名。
    static func visibleDeviceName(_ name: String) -> String {
        guard isF90mSerial(name) else { return name }
        let serial = normalize(name)
        return serial.count < 8 ? "****" : "****" + String(serial.suffix(4))
    }

    /// 用于自动选择和提示。没有登记前缀的方案仍可手选。
    static func firmwareProfiles(for serial: String?) -> [FirmwareProfile] {
        switch normalize(serial).prefix(4) {
        case "0WDA": return [.mzmix2024, .untested]
        case "4LDA", "4LDB": return [.mz3_30]
        case "36DB": return [.fz3_110]
        case "36DC": return [.fz330]
        case "0MDA": return [.cz90]
        case "2PDD", "2PDE": return [.mzmix25]
        case "2PDA": return [.mzmax2025, .mmax2]
        case "1RDA", "1RDF": return [.mmax2]
        case "2VDA": return [.mmax110mk2]
        case "0KDK": return [.f2z110max]
        case "N9DF", "N9DP": return [.f90m]
        default: return []
        }
    }

    static func firmwareWarning(for serial: String?, profile: FirmwareProfile) -> String? {
        let code = normalize(serial).prefix(4)
        let profiles = firmwareProfiles(for: serial)
        let vehicle = scanLabel(serial) ?? (code.count == 4 ? "前缀 \(code) 的车辆" : "当前车辆")
        if profiles.isEmpty {
            return "\(vehicle) 没有自动匹配的方案。请核对所选【\(profile.rawValue)】的板型和固件版本。"
        }
        if !profiles.contains(profile) {
            return "识别到 \(vehicle)，与所选【\(profile.rawValue)】不符。请核对板型和固件版本。"
        }
        if code == "2PDA" {
            return "2PDA 对应多个车型。请核对实车为【\(profile.rawValue)】。"
        }
        return nil
    }

    static func scanLabel(_ serial: String?) -> String? {
        if let match = find(serial) {
            if match.code == "N9DF" { return match.displayName }
            return "\(match.displayName) (\(match.code))"
        }
        guard looksLikeSerial(serial) else { return nil }
        return "未知车型 (\(normalize(serial).prefix(4)))"
    }

    /// 未登记的广播名只用于筛选扫描结果，不参与车型或固件匹配。
    private enum NameKind: Int {
        case other, candidate, legacy, known
    }

    private static func nameKind(_ serial: String?) -> NameKind {
        guard let raw = serial?.trimmingCharacters(in: .whitespacesAndNewlines),
              (14...15).contains(raw.count),
              raw.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return .other }
        let text = raw.uppercased()
        if text.hasPrefix("NBNAVI") { return .other }
        if grouped[String(text.prefix(4))] != nil { return .known }
        if text.hasPrefix("0W") { return .legacy }
        return text.filter(\.isNumber).count >= 5 ? .candidate : .other
    }

    static func isKnownSerial(_ serial: String?) -> Bool {
        nameKind(serial) == .known
    }

    static func looksLikeSerial(_ serial: String?) -> Bool {
        nameKind(serial) != .other
    }

    /// 广播、上次扫描与 GAP 名可能不同。优先保留已知车型，同级按输入顺序取原名。
    static func preferredName(_ candidates: [String]) -> String {
        var best = ""
        var bestKind = NameKind.other
        for name in candidates where !name.isEmpty {
            let kind = nameKind(name)
            if kind == .known { return name }
            if best.isEmpty || kind.rawValue > bestKind.rawValue {
                best = name
                bestKind = kind
            }
        }
        return best
    }
}
