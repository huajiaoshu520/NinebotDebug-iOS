import Foundation

enum ThemeAction: Sendable {
    case refresh
    case storage
    case cleanStorage(MTHCatalog)
    case upload(NTMFile, Bool)
    case select(Int, MTHCatalog)
    case delete(MTHSlot, MTHCatalog)

    var label: String {
        switch self {
        case .refresh: return "刷新主题槽位"
        case .storage: return "读取存储空间"
        case .cleanStorage: return "清理主题残留"
        case .upload(let file, let activate): return (activate ? "上传并启用" : "上传") + "「\(file.name)」"
        case .select(255, _): return "恢复内置主题"
        case .select(let index, _): return "启用槽位 \(index + 1)"
        case .delete(let item, _): return "删除槽位 \(item.id + 1) 的「\(item.title.isEmpty ? item.slug : item.title)」"
        }
    }

    // Never include theme names, device identifiers or credentials in a trace.
    var logLabel: String {
        switch self {
        case .upload(let file, let activate):
            return "上传 \(file.data.count) 字节，上传后启用=\(activate)，主表指令 10=\(file.usesNeedleSmoothing)"
        case .delete(let item, _): return "删除槽位 \(item.id + 1)"
        case .refresh, .select, .storage, .cleanStorage: return label
        }
    }

    func run(client: MTHClient, session: VehicleSession? = nil,
             onStage: @escaping @Sendable (String) -> Void = { _ in },
             progress: @escaping @Sendable (Int) -> Void) throws -> MTHCatalog {
        client.onStage = onStage
        switch self {
        case .refresh: return try client.catalog()
        case .storage: return try client.storage(session: session)
        case .cleanStorage(let catalog): return try client.cleanStorage(from: catalog, session: session)
        case .upload(let file, let activate):
            return try client.upload(file, activate: activate) { offset, total in
                if total > 0 { progress(min(100, offset * 100 / total)) }
            }
        case .select(let id, let catalog): return try client.select(id, from: catalog)
        case .delete(let item, let catalog): return try client.delete(item.id, from: catalog)
        }
    }
}

/// This local pair was independently validated with both V27 receivers.
/// Neither an identical file name nor a shared slug is proof of compatibility.
extension NTMFile {
    var hasVerifiedAlternative: Bool {
        data.count == 150388 && sha256Hex(data) == "fbb30036e91fa383610d332dd11135b38edc5ab887e34111a10178fabd62bc29"
    }

    func compatibleCopy() throws -> Self {
        guard hasVerifiedAlternative else { throw Failure("当前主题没有经过验证的兼容副本。") }
        return try Self.bundledAlternative()
    }

    static func bundledAlternative() throws -> Self {
        guard let url = Bundle.main.url(forResource: "BMW_iD6_V27_Compat", withExtension: "ntm") else {
            throw Failure("找不到兼容副本，请重新选择主题。")
        }
        let alternative = try Self(url: url)
        guard sha256Hex(alternative.data) == "81cd7e60c829c80540c62545402a9188a1f177f600448c63eecdef5cbb1a4b92",
              !alternative.usesNeedleSmoothing else { throw Failure("兼容副本校验失败，已保留原文件。") }
        return alternative
    }
}
