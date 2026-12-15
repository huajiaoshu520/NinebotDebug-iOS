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
        guard let match = find(serial) else { return nil }
        return "\(match.displayName) (\(match.code))"
    }

    static func isKnownSerial(_ serial: String?) -> Bool {
        let value = normalize(serial)
        guard (14...15).contains(value.count),
              value.allSatisfy({ $0.isLetter || $0.isNumber }) else { return false }
        return grouped[String(value.prefix(4))] != nil
    }

    /// 广播名像不像车辆 SN：14–15 位字母数字，且前四位在车型表里或形如 0Wxx
    static func looksLikeSerial(_ value: String?) -> Bool {
        let text = normalize(value)
        guard (14...15).contains(text.count),
              text.allSatisfy({ $0.isLetter || $0.isNumber }) else { return false }
        return grouped[String(text.prefix(4))] != nil || text.hasPrefix("0W")
    }
}
