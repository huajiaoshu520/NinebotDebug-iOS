import Foundation

struct MTHSlot: Identifiable, Sendable, Equatable {
    let id: Int
    let slug: String
    let title: String
    let size: Int
    let crc: UInt32
}

struct MTHCatalog: Sendable, Equatable {
    let slots: [MTHSlot]
    let active: Int     // 255 表示内置主题
    let sequence: UInt32
    let transport: MTHTransport
    let limit: Int
    var storage: ThemeStorage? = nil
    var storageRequested = false
    var marketReceiver = false
    var market2 = false
}

/// A catalog read proved storage succeeded, but the requested activation did not.
struct MTHSavedInactive: LocalizedError {
    let catalog: MTHCatalog
    let slot: Int
    var errorDescription: String? {
        "主题已保存到槽位 \(slot + 1)，尚未启用。可在该槽位点「启用」，无需重复上传。"
    }
}

/// 每个后台任务独占一个客户端。MTH1 的偏移量和进度都以字节计。
final class MTHClient {
    private enum Operation: UInt8 {
        case hello = 1, list = 2, begin = 16, data = 17, commit = 18, select = 32, delete = 33
        case fsStat = 48, fsList = 49
    }

    private enum Failure: LocalizedError {
        case link(Error), invalid(String), refused(UInt8), inconsistent, uncertain

        var errorDescription: String? {
            switch self {
            case .link(let error): return error.localizedDescription
            case .invalid(let message): return message
            case .inconsistent: return "仪表主题目录不完整或已变化，请重新刷新。"
            case .uncertain: return "无法核实仪表上的操作结果。请先刷新主题槽位，再决定是否重试。"
            case .refused(let code):
                switch code {
                case 1: return "仪表拒绝了请求，请刷新槽位并检查接收状态。"
                case 2: return "请停车挂 P 挡后再操作。"
                case 3: return "仪表主题槽位已满。"
                case 4: return "仪表内存分配或存储读写失败（状态 4）。"
                case 5: return "仪表校验主题数据失败。"
                case 6: return "仪表不支持此主题格式（状态 6）。请核对仪表版本和主题所需功能。"
                case 7: return "仪表忙或槽位已变化，请刷新槽位。中断后请选同一文件续传，或重新开启接收。"
                default: return "仪表拒绝了主题请求（状态 \(code)）。"
                }
            }
        }
    }

    private struct Reply {
        let slot: Int
        let offset: Int
        let length: Int
        let crc: UInt32
        let body: Data
    }

    var onStage: @Sendable (String) -> Void = { _ in }
    var onReconnect: @Sendable (Int, Int) -> Void = { _, _ in }

    private let open: (MTHTransport) throws -> MTHChannel
    private var channel: MTHChannel?
    private var sequence = UInt32.random(in: 1...UInt32.max)
    private var limit = 0
    private var marketReceiver = false
    private var market2 = false
    private static let maximum = 1_048_576

    convenience init(host: String) {
        self.init { try MTHSocket(host: host, transport: $0) }
    }

    init(open: @escaping (MTHTransport) throws -> MTHChannel) {
        self.open = open
    }

    private static func word(_ data: Data, at offset: Int) -> UInt32 {
        data[offset..<(offset + 4)].reversed().reduce(UInt32.zero) { $0 << 8 | UInt32($1) }
    }

    private static func string(_ field: Data) -> String? {
        guard let end = field.firstIndex(of: 0) else { return nil }
        return String(data: field[..<end], encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func call(_ op: Operation, slot: Int = 0, offset: Int = 0, length: Int = 0,
                      crc: UInt32 = 0, payload: Data = Data()) throws -> Reply {
        try Task.checkCancellation()
        guard let channel else { throw Failure.invalid("尚未连接仪表主题服务。") }
        sequence &+= 1
        var packet = Data("MTH1".utf8)
        packet.append(contentsOf: [1, op.rawValue, UInt8(slot), 0])
        func append(_ value: UInt32) {
            withUnsafeBytes(of: value.littleEndian) { packet.append(contentsOf: $0) }
        }
        append(sequence)
        append(UInt32(offset))
        append(UInt32(length))
        append(crc)
        packet.append(payload)

        let timeout: TimeInterval
        switch op {
        case .hello where channel.transport == .udp: timeout = 1.2
        case .commit, .select, .delete: timeout = 14
        case .fsStat where slot == 1: timeout = 14
        default: timeout = channel.transport == .udp ? 3.75 : 3
        }
        func traceName() -> String {
            let name = String(describing: op).uppercased()
            return op == .data ? "\(name) 字节偏移 \(offset)" : name
        }
        let bytes: Data
        do {
            bytes = Data(try channel.exchange(packet, timeout: timeout))
        } catch is CancellationError { throw CancellationError() }
        catch {
            onStage("\(traceName()) 通信失败，错误码 \((error as NSError).code)")
            throw Failure.link(error)
        }
        try Task.checkCancellation()
        guard (24...1200).contains(bytes.count), bytes.prefix(5) == packet.prefix(5),
              bytes[5] == (op.rawValue | 0x80), Self.word(bytes, at: 8) == sequence else {
            throw Failure.invalid("仪表主题应答与请求不符。")
        }
        guard bytes[7] == 0 else {
            onStage("\(traceName()) 被拒绝，status=\(bytes[7])")
            throw Failure.refused(bytes[7])
        }
        return Reply(slot: Int(bytes[6]), offset: Int(Self.word(bytes, at: 12)),
                     length: Int(Self.word(bytes, at: 16)), crc: Self.word(bytes, at: 20),
                     body: Data(bytes.dropFirst(24)))
    }

    private func close() {
        channel?.close()
        channel = nil
    }

    // 初次探测可从 UDP 回退到 TCP。已有断点时只重新打开已确认的通道。
    private func handshake(_ mode: MTHTransport) throws {
        close()
        try Task.checkCancellation()
        onStage("HELLO \(mode.rawValue) \(MTHSocket.themePort)")
        do { channel = try open(mode) }
        catch is CancellationError { throw CancellationError() }
        catch { throw Failure.link(error) }
        let hello = try call(.hello)
        guard hello.length == 1 else { throw Failure.invalid("仪表不支持 NTM1 主题。") }
        guard hello.crc == 0x314D544E else {
            throw Failure.invalid("仪表不支持当前八槽主题服务，请核对固件版本。")
        }
        market2 = hello.body == Data("MKT2".utf8)
        marketReceiver = market2 || hello.body == Data("MKT1".utf8)
        limit = hello.offset == 0 ? Self.maximum : min(hello.offset, Self.maximum)
    }

    private func connect(tcpOnly: Bool = false) throws {
        if !tcpOnly {
            do { try handshake(.udp); return }
            catch Failure.link { try Task.checkCancellation() }
        }
        do { try handshake(.tcp) }
        catch Failure.link {
            throw Failure.invalid("未连上仪表的八槽主题服务，请核对热点及固件版本，并在仪表上手动开启接收。")
        }
    }

    func catalog() throws -> MTHCatalog {
        defer { close() }
        try connect()
        return try readCatalog()
    }

    /// Older eight-slot receivers may reject or ignore the optional FS operations.
    /// Keep the successful LIST result even if a storage extension is unavailable.
    func storage(session: VehicleSession?) throws -> MTHCatalog {
        defer { close() }
        try connect()
        var result = try readCatalog()
        result.storageRequested = true
        do {
            var stats = try storageStats(session: session)
            try loadEntries(into: &stats)
            result.storage = stats
        } catch is CancellationError { throw CancellationError() }
        catch { onStage("未取得存储统计，已保留槽位信息") }
        return result
    }

    private func storageStats(session: VehicleSession?, cleaning: Bool = false) throws -> ThemeStorage {
        let response = try call(.fsStat, slot: cleaning ? 1 : 0)
        guard response.body.count == response.length,
              let stats = ThemeStorage(payload: response.body, session: session,
                                       reclaimedBytes: cleaning ? response.offset : 0,
                                       reclaimedFiles: cleaning ? response.slot : 0)
        else { throw Failure.invalid("仪表存储统计异常，请重新读取。") }
        return stats
    }

    private func loadEntries(into stats: inout ThemeStorage) throws {
        do { stats.entries = try optionalEntries() }
        catch is CancellationError { throw CancellationError() }
        catch {
            // Preserve valid stats for display, but don't accept a partial or malformed listing as a snapshot.
            stats.invalidateCleanup()
            onStage("主题文件列表不完整，已禁用本次清理")
        }
    }

    private func optionalEntries() throws -> [ThemeStorage.Entry]? {
        var entries = [ThemeStorage.Entry]()
        var names = Set<String>()
        var index = 0
        do {
            for _ in 0..<64 {
                let page = try call(.fsList, offset: index, length: 4, payload: Data("/data/mios\0".utf8))
                guard page.slot <= 1, page.offset <= 4, page.length == page.offset * 72,
                      page.body.count == page.length, page.offset > 0 || page.slot == 0 else { throw Failure.inconsistent }
                index += page.offset
                for i in 0..<page.offset {
                    let record = page.body.slice(i * 72, (i + 1) * 72)
                    let name = record.dropFirst(8).prefix { $0 != 0 }
                    if name.elementsEqual(".".utf8) || name.elementsEqual("..".utf8) { continue }
                    guard let item = ThemeStorage.Entry(record: record), names.insert(item.name).inserted else {
                        throw Failure.inconsistent
                    }
                    entries.append(item)
                }
                if page.slot == 0 {
                    return entries.sorted {
                        if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
                        return $0.name < $1.name
                    }
                }
            }
        } catch Failure.refused where index == 0 {
            onStage("仪表未提供主题文件列表")
            return nil
        }
        throw Failure.inconsistent
    }

    /// A confirmed cleanup is bound to a specific authenticated connection and
    /// snapshot. Never send a file path or repeat a cleanup on a lost reply.
    func cleanStorage(from expected: MTHCatalog, session: VehicleSession?) throws -> MTHCatalog {
        guard let session, let previous = expected.storage, previous.session == session, previous.canClean else {
            throw Failure.invalid("请在本次认证后重新读取存储空间，再确认清理。")
        }
        defer { close() }
        try connect()
        let current = try readCatalog()
        func matchesCatalog(_ other: MTHCatalog) -> Bool {
            other.sequence == expected.sequence && other.slots == expected.slots &&
            other.active == expected.active && other.limit == expected.limit
        }
        guard matchesCatalog(current) else { throw Failure.inconsistent }
        let entries = previous.entries == nil ? nil : try optionalEntries()
        var fresh = try storageStats(session: session)
        fresh.entries = entries
        guard fresh == previous else {
            throw Failure.invalid("仪表存储内容已变化，未清理。请重新读取后确认。")
        }
        try Task.checkCancellation()
        do {
            let cleaned = try storageStats(session: nil, cleaning: true)
            guard cleaned.totalBytes == previous.totalBytes, cleaned.blockSize == previous.blockSize,
                  cleaned.reclaimedFiles <= previous.orphanFiles,
                  cleaned.reclaimedBytes <= previous.orphanBytes else { throw Failure.uncertain }
            var result: MTHCatalog
            do { result = try readCatalog() }
            catch is CancellationError { throw CancellationError() }
            catch { throw Failure.uncertain }
            guard matchesCatalog(result) else { throw Failure.uncertain }
            var stats = cleaned
            try loadEntries(into: &stats)
            result.storage = stats
            return result
        } catch is CancellationError { throw CancellationError() }
        catch Failure.refused(let status) {
            throw Failure.invalid("仪表拒绝清理请求（状态 \(status)），请重新读取存储空间。")
        } catch {
            throw Failure.invalid("清理结果未核实，请先重新读取存储空间。未重复发送清理请求。")
        }
    }

    private func readCatalog() throws -> MTHCatalog {
        if channel?.transport == .udp {
            for _ in 0..<3 {
                do { return try snapshot(.udp) }
                catch Failure.inconsistent { continue }
                catch Failure.link { continue }
            }
            try connect(tcpOnly: true)
        }
        return try snapshot(.tcp)
    }

    private func snapshot(_ transport: MTHTransport) throws -> MTHCatalog {
        let first = try call(.list, length: transport == .udp ? 4 : 0)
        guard first.body.count == first.length else { throw Failure.inconsistent }
        var records = first.body
        if transport == .udp, first.length == 256 {
            let second = try call(.list, offset: 4, length: 4)
            guard second.length == 256, second.body.count == 256,
                  first.crc == second.crc, first.slot == second.slot,
                  first.offset == second.offset else { throw Failure.inconsistent }
            records.append(second.body)
        }
        guard records.count == 512 else { throw Failure.inconsistent }
        var slots: [MTHSlot] = []
        for index in 0..<8 {
            let start = index * 64
            guard records[start] != 0 else { continue }
            let size = Int(Self.word(records, at: start + 4))
            guard (129...Self.maximum).contains(size),
                  let slug = Self.string(records[(start + 12)..<(start + 32)]), !slug.isEmpty else {
                throw Failure.inconsistent
            }
            let title = Self.string(records[(start + 32)..<(start + 64)]) ?? ""
            slots.append(MTHSlot(id: index, slug: slug, title: title.isEmpty ? slug : title,
                                 size: size, crc: Self.word(records, at: start + 8)))
        }
        guard first.slot == 255 || slots.contains(where: { $0.id == first.slot }) else {
            throw Failure.inconsistent
        }
        onStage("LIST 已用 \(slots.count)/8，\(first.slot == 255 ? "内置主题" : "当前槽位 \(first.slot + 1)")")
        return MTHCatalog(slots: slots, active: first.slot, sequence: first.crc,
                          transport: transport, limit: limit, marketReceiver: marketReceiver, market2: market2)
    }

    // 在写入 Flash 后丢失应答时只重新读取目录，决不补发提交、删除或清除接收缓冲区。
    private func verifiedChange(_ perform: () throws -> Void,
                                matches: (MTHCatalog) -> Bool) throws -> MTHCatalog {
        var reconnect = false
        do { try perform() }
        catch Failure.link {
            onStage("操作应答丢失，仅重新读取目录")
            reconnect = true
        }
        let result: MTHCatalog
        do {
            if reconnect { try connect() }
            do { result = try readCatalog() }
            catch Failure.link where !reconnect {
                try connect()
                result = try readCatalog()
            }
        } catch is CancellationError { throw CancellationError() }
        catch { throw Failure.uncertain }
        guard matches(result) else { throw Failure.uncertain }
        return result
    }

    func select(_ slot: Int, from catalog: MTHCatalog) throws -> MTHCatalog {
        try change(.select, slot: slot, from: catalog)
    }

    func delete(_ slot: Int, from catalog: MTHCatalog) throws -> MTHCatalog {
        try change(.delete, slot: slot, from: catalog)
    }

    private func change(_ op: Operation, slot: Int, from catalog: MTHCatalog) throws -> MTHCatalog {
        let builtin = slot == 255 && op == .select
        let item = catalog.slots.first { $0.id == slot }
        guard builtin || ((0..<8).contains(slot) && item != nil) else {
            throw Failure.invalid("请选择有效的主题槽位。")
        }
        guard op != .delete || catalog.active != slot else {
            throw Failure.invalid("请先切换到其他主题，再删除此槽位。")
        }
        defer { close() }
        try connect()
        let current = try readCatalog()
        guard current.sequence == catalog.sequence, current.active == catalog.active,
              current.slots == catalog.slots else { throw Failure.inconsistent }
        return try verifiedChange({
            let reply = try call(op, slot: slot, offset: builtin ? 0 : Int(current.sequence),
                                 length: builtin ? 0 : 1, crc: item?.crc ?? 0)
            if op == .select, reply.slot != slot { throw Failure.inconsistent }
        }, matches: { updated in
            let actual = updated.slots.first { $0.id == slot }
            return op == .delete ? actual == nil : updated.active == slot && actual == item
        })
    }

    func upload(_ file: NTMFile, activate: Bool,
                progress: @escaping @Sendable (Int, Int) -> Void) throws -> MTHCatalog {
        let requiresMarket2 = file.requiresMarket2
        let total = file.data.count
        guard let slug = Self.string(file.data[28..<48]), !slug.isEmpty else {
            throw Failure.invalid("主题包缺少有效的主题标识。")
        }
        let allowed = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_-.".utf8
        guard !slug.hasPrefix("."), !slug.hasSuffix("."), !slug.contains(".."), slug.utf8.allSatisfy(allowed.contains), file.data[47] == 0, file.data[79] == 0,
              Data(slug.utf8) == file.data[28..<48].prefix(while: { $0 != 0 }) else {
            throw Failure.invalid("此主题标识或标题不符合本地仪表格式。")
        }
        var label = Data(slug.utf8)
        label.append(Data(count: 20 - label.count))
        defer { close() }
        try connect()
        let legacyReason = file.manual8Incompatibility
        func checkSize() throws {
            // Check again on each reconnect, before BEGIN or a resumed DATA.
            if requiresMarket2 && !market2 { throw Failure.invalid(NTMFile.market2Reason) }
            if !marketReceiver {
                if let reason = legacyReason { throw Failure.invalid("当前八槽仪表不支持此主题。"+reason+" 未发送主题。") }
                if slug.contains(".") { throw Failure.invalid("此主题标识需要商店兼容仪表。") }
            }
            guard total <= limit else { throw Failure.invalid("主题大小超过仪表上限 \(limit) 字节。") }
        }
        try checkSize()
        guard let transport = channel?.transport else { throw Failure.invalid("尚未连接仪表主题服务。") }
        let recoveryLimit = 6
        var links = 0, restarts = 0, fullRetries = 0
        var slot = 0, offset = 0, chunkRetries = 0
        var displayed = -1
        func report() {
            let percent = min(99, offset * 100 / total)
            if percent != displayed {
                displayed = percent
                progress(min(offset, total - 1), total)
            }
        }
        func begin(resumingThrough end: Int? = nil) throws {
            let reply = try call(.begin, slot: activate ? 1 : 0, length: total, crc: file.sum, payload: label)
            guard (0..<8).contains(reply.slot), reply.offset <= total else {
                throw Failure.invalid("仪表分配的主题槽位或断点异常。")
            }
            // 一次只发一片。丢应答时只有未收到或已收到这两种合法位置。
            if let end, reply.slot != slot || (reply.offset != offset && reply.offset != end) {
                onStage("BEGIN 断点变化，原槽 \(slot + 1) 已确认 \(offset)，回复槽 \(reply.slot + 1) 偏移 \(reply.offset)")
                throw Failure.invalid("接收槽位或断点已改变，已停止续传。请重新核对仪表和主题槽位。")
            }
            slot = reply.slot
            offset = reply.offset
            onStage("BEGIN 槽位 \(slot + 1)，断点 \(offset)/\(total)，每片 384 字节")
            chunkRetries = 0
            report()
        }
        func recover(through end: Int) throws {
            // HELLO 和 BEGIN 自身也可能丢应答，和 DATA 共用一次上传的重连上限。
            var failed = 0
            while links < recoveryLimit {
                try Task.checkCancellation()
                links += 1
                onStage("DATA 重连 \(links)/\(recoveryLimit)，已确认 \(offset)/\(total)")
                onReconnect(links, recoveryLimit)
                if failed > 0 {
                    for _ in 0..<(min(failed, 4) * 5) {
                        try Task.checkCancellation()
                        Thread.sleep(forTimeInterval: 0.05)
                    }
                }
                do {
                    try handshake(transport)
                    try checkSize()
                    try begin(resumingThrough: end)
                    onStage("已核对断点，继续上传 \(offset)/\(total)")
                    onReconnect(0, recoveryLimit)
                    return
                } catch Failure.link {
                    failed += 1
                    close()
                    onStage("重连 \(links)/\(recoveryLimit) 未取得有效断点")
                }
            }
            try Task.checkCancellation()
            onStage("DATA 已达重连上限，已确认 \(offset)/\(total)，未提交")
            throw Failure.invalid("主题上传中断，已确认 \(offset)/\(total) 字节，已重连 \(links) 次。请保持仪表接收页打开，核对热点后选择同一文件重试。")
        }
        while true {
            try begin()
            while offset < total {
                let end = min(offset + 384, total)
                let chunk = file.data.subdata(in: offset..<end)
                do {
                    let ack = try call(.data, slot: slot, offset: offset, length: chunk.count,
                                       crc: NTMFile.crc(chunk), payload: chunk)
                    guard ack.slot == slot, ack.offset == end else {
                        throw Failure.invalid("主题分片应答的槽位或偏移量不符。")
                    }
                    offset = end
                    chunkRetries = 0
                    report()
                } catch Failure.refused(5) where chunkRetries < 5 {
                    chunkRetries += 1
                } catch Failure.refused(1) where restarts < 2 {
                    restarts += 1
                    do { try begin(resumingThrough: end) }
                    catch Failure.link { try recover(through: end) }
                } catch Failure.link {
                    try recover(through: end)
                }
            }
            do {
                let result = try verifiedChange({
                    onStage("COMMIT 提交到槽位 \(slot + 1)，已传完 \(total) 字节")
                    let reply = try call(.commit, slot: slot, crc: file.sum)
                    guard reply.offset == slot else {
                        throw Failure.uncertain
                    }
                }, matches: { updated in
                    updated.slots.contains {
                        $0.id == slot && $0.size == total && $0.crc == file.sum && $0.slug == slug
                    }
                })
                if activate, result.active != slot {
                    onStage("已核实槽位 \(slot + 1) 的内容，未启用")
                    throw MTHSavedInactive(catalog: result, slot: slot)
                }
                onStage("已回读槽位 \(slot + 1) 并核对长度和 CRC")
                progress(total, total)
                return result
            } catch Failure.refused(6) where !marketReceiver && file.usesNeedleSmoothing {
                throw Failure.invalid("仪表在提交时拒绝此主题（状态 6）。主表含平滑指针指令，早期八槽版不支持，请改用兼容主题。")
            } catch Failure.refused(5) where fullRetries < 2 {
                fullRetries += 1
            }
        }
    }
}
