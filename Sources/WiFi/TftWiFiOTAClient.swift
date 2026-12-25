import Foundation
import Network

/// TFT Wi-Fi OTA。WRITE 遵循 Android 2.9.0 Build 84 的成功应答语义。
/// 合并同一批的重传请求，校验前清理迟到的 WRITE 应答。
struct TftWiFiOTAClient {
    enum ConnectionError: LocalizedError {
        case localNetworkDenied
        case unavailable(String)

        var errorDescription: String? {
            switch self {
            case .localNetworkDenied:
                return "没有「本地网络」权限：请到系统设置的「隐私与安全性 → 本地网络」中允许 No.9调试。"
            case .unavailable(let reason):
                return reason
            }
        }
    }

    private let makeConnection: (String) -> TftTcpConnection

    init(makeConnection: @escaping (String) -> TftTcpConnection = {
        NetworkTcpConnection(host: $0, connectTimeout: 8)
    }) {
        self.makeConnection = makeConnection
    }

    struct Timing {
        var beginTimeout: TimeInterval = 8
        /// WRITE 允许仪表用满整批的 20 秒应答时间。迟到的碎片不会重置整批期限。
        var writeTimeout: TimeInterval = 20
        var writeWindowLimit: TimeInterval = 20
        var verifyTimeout: TimeInterval = 20
        /// 收到「重传」之后，等多久没有新的应答才算安静（车机对乱序的包会每包回一条重传请求）
        var quietAfterResend: TimeInterval = 0.5
        var maxResends = 5
        /// 每 4 包（约 548 字节）交给协议栈一次，对应车机 AP 的 512 字节读取 / 1024 字节 kfifo
        var packetsPerSend = 4

        static let production = Timing()
    }

    struct Events {
        var onStage: (String) -> Void = { _ in }
        /// (百分比, 已确认的包数, 总包数)
        var onProgress: (Int, Int, Int) -> Void = { _, _, _ in }
        /// 每一帧：("c" 手机→车机 / "d" 车机→手机, 十六进制)。默认不记，测试用它逐帧比对
        var onTrace: (String, String) -> Void = { _, _ in }
        /// 写入前再次确认仪表与热点。TCP 建连本身不能确认连接目标的身份。
        var validateConnection: () async throws -> Void = {}
        /// 连上车机之后调用一次（发 IAP BEGIN 之前）
        var onConnected: () -> Void = {}
        var onTransferStart: @MainActor () -> Void = {}
        var onFinalizing: @MainActor () -> Void = {}
    }

    /// 对外的入口：校验地址，连仪表的 16868 端口，跑 transfer。错误信息直接给用户看。
    func write(
        firmware: Data,
        host: String,
        validateConnection: @escaping () async throws -> Void = {},
        onBegin: @escaping () -> Void = {},
        onTransferStart: @escaping @MainActor () -> Void = {},
        onFinalizing: @escaping @MainActor () -> Void = {},
        onStage: @escaping (String) -> Void,
        onProgress: @escaping (Int, Int, Int) -> Void
    ) async throws {
        var events = Events(onStage: onStage, onProgress: onProgress)
        events.validateConnection = validateConnection
        events.onConnected = onBegin
        events.onTransferStart = onTransferStart
        events.onFinalizing = onFinalizing
        try await Self.transfer(firmware: firmware, openConnection: {
            try await openInstrumentConnection(host: host, onStage: onStage)
        }, events: events)
    }

    func testConnection(host: String, onStage: (String) -> Void = { _ in }) async throws {
        onStage("正在测试仪表 TCP \(host):\(TftWiFiOta.tcpPort)…")
        let connection = try await openInstrumentConnection(host: host, onStage: onStage)
        defer { connection.close() }
        try Task.checkCancellation()
    }

    /// 连续多次 TCP 握手测速，返回每次成功连接的往返延迟（毫秒）。
    func measureLatency(host: String, samples: Int = 3, onStage: (String) -> Void = { _ in }) async throws -> [Int] {
        let count = max(1, samples)
        var rtts: [Int] = []
        var lastError: Error?
        for idx in 1...count {
            try Task.checkCancellation()
            onStage("延迟连通测试（\(idx)/\(count)）\(host):\(TftWiFiOta.tcpPort)…")
            let started = ProcessInfo.processInfo.systemUptime
            do {
                let connection: TftTcpConnection
                if idx == 1 {
                    connection = try await openInstrumentConnection(host: host, onStage: onStage)
                } else {
                    connection = try await Self.open(makeConnection(host))
                }
                let elapsedMs = max(1, Int(((ProcessInfo.processInfo.systemUptime - started) * 1000).rounded()))
                connection.close()
                rtts.append(elapsedMs)
            } catch {
                lastError = error
                if idx == 1 { throw error }
            }
            if idx < count {
                try await Task.sleep(nanoseconds: 120_000_000)
            }
        }
        if rtts.isEmpty, let lastError { throw lastError }
        return rtts
    }

    private func openInstrumentConnection(host: String, onStage: (String) -> Void) async throws -> TftTcpConnection {
        guard let address = IPv4Address(host) else { throw BLEError.message("仪表 Wi-Fi 地址无效") }
        // 与仪表的 BLE 地址解析保持一致，只允许私有和链路本地 IPv4 地址。
        let octets = Array(address.rawValue)
        let isLocal = octets[0] == 10
            || (octets[0] == 172 && (16...31).contains(octets[1]))
            || (octets[0] == 192 && octets[1] == 168)
            || (octets[0] == 169 && octets[1] == 254)
        guard isLocal, octets[3] != 0, octets[3] != 255 else { throw BLEError.message("仪表 Wi-Fi 地址无效") }
        // 热点可能先于仪表 TCP 服务就绪。仅重试初次建连，最多 3 × 8 秒 + 2 × 400 毫秒。
        let maxAttempts = 3
        var attempt = 1
        while true {
            try Task.checkCancellation()
            do {
                return try await Self.open(makeConnection(host))
            } catch ConnectionError.unavailable(let reason) where attempt < maxAttempts {
                try Task.checkCancellation()
                attempt += 1
                onStage("仪表 TCP 暂未连通，准备重试（\(attempt)/\(maxAttempts)）：\(reason)")
                try await Task.sleep(nanoseconds: 400_000_000)
            }
        }
    }

    private static func open(_ connection: TftTcpConnection) async throws -> TftTcpConnection {
        do {
            try await connection.open()
            return connection
        } catch {
            connection.close()
            try Task.checkCancellation()
            throw error
        }
    }

    static func transfer(firmware: Data, connection: TftTcpConnection,
                         timing: Timing = .production, events: Events = Events()) async throws {
        try await transfer(firmware: firmware, openConnection: { try await open(connection) },
                           timing: timing, events: events)
    }

    private static func transfer(firmware: Data, openConnection: () async throws -> TftTcpConnection,
                                 timing: Timing = .production, events: Events) async throws {
        guard !firmware.isEmpty else { throw BLEError.message("TFT 固件为空") }
        guard let firmwareSize = UInt32(exactly: firmware.count) else {
            throw BLEError.message("TFT 固件大小超出协议限制")
        }
        let packetCount = (firmware.count + TftWiFiOta.packetSize - 1) / TftWiFiOta.packetSize
        var stream = TftResponseStream()

        try Task.checkCancellation()
        let connection = try await openConnection()
        defer { connection.close() }
        try Task.checkCancellation()
        try await events.validateConnection()
        try Task.checkCancellation()
        events.onConnected()
        events.onStage("已连上车机，发送 IAP BEGIN（\(firmware.count) 字节，共 \(packetCount) 包）")

        // 1. IAP BEGIN：payload = u32(大小) + 整个固件的 MD5
        var beginPayload = Data.le32(firmwareSize)
        beginPayload.append(md5(firmware))
        try Task.checkCancellation()
        let begin = try await exchange(TftWiFiOta.request(command: TftWiFiOta.cmdIapBegin, index: 0, payload: beginPayload),
                                       timeout: timing.beginTimeout, stage: "TFT Wi-Fi IAP BEGIN",
                                       connection: connection, stream: &stream, events: events)
        guard begin.status == 0 else {
            throw BLEError.message("TFT Wi-Fi IAP BEGIN 被车机拒绝：\(TftWiFiOta.statusText(begin.status))")
        }
        let ack = TftBeginAck(payload: begin.payload)
        let packetIndex = ack.resumeIndex >= 0 ? ack.resumeIndex + 1 : 0
        guard packetIndex >= 0, packetIndex <= packetCount else {
            throw BLEError.message("车机给出的断点位置非法：\(ack.resumeIndex)/\(packetCount)")
        }
        events.onStage("IAP BEGIN 成功；window=\(ack.window)，resume=\(ack.resumeIndex)，共 \(packetCount) 包"
                       + (ack.resumeIndex >= 0 ? "（车机保留了上次同一固件的断点，从第 \(packetIndex + 1) 包继续）" : ""))

        try await TftPacketTransfer.run(
            hasPackets: packetIndex < packetCount,
            onTransferStart: events.onTransferStart, onFinalizing: events.onFinalizing,
            onCancel: { connection.close() }
        ) {
            try await writePackets(firmware: firmware, startingPacket: packetIndex, packetCount: packetCount,
                                   ack: ack, connection: connection, stream: &stream, timing: timing, events: events)
        }

        // 校验开始后不能再中止。独立任务保留校验应答等待和重启后的稳定时间。
        try await Task { [stream] in
            try await finalize(firmware: firmware, connection: connection, stream: stream, timing: timing, events: events)
        }.value
    }

    private static func writePackets(firmware: Data, startingPacket: Int, packetCount: Int,
                                     ack: TftBeginAck, connection: TftTcpConnection, stream: inout TftResponseStream,
                                     timing: Timing, events: Events) async throws {
        // 2. IAP WRITE：一个窗口一个确认。序号字段 = 序号 % window；窗口最后一包或最后一包才应答
        var packetIndex = startingPacket
        var resends = 0
        var loggedAlternateIndex = false
        while packetIndex < packetCount {
            try Task.checkCancellation()
            let window = ack.window
            // 窗口按「序号字段 = 序号 % window」划分（车机在序号字段 == window-1 或最后一包时才应答）。
            // 断点续传的起点不在窗口边界上：从 101 续传时车机会在 127 处先应答一次，
            // 所以这里也先发 101…127 等这一次确认，再发下一窗。
            let windowEnd = min(packetCount - 1, packetIndex + (window - 1 - packetIndex % window))
            var batch = Data()
            for index in packetIndex...windowEnd {
                let offset = index * TftWiFiOta.packetSize
                let end = min(firmware.count, offset + TftWiFiOta.packetSize)
                let frame = TftWiFiOta.request(command: TftWiFiOta.cmdIapWrite, index: index % window,
                                               payload: firmware.slice(offset, end))
                events.onTrace("c", Hex.string(frame))
                batch.append(frame)
                if (index - packetIndex + 1) % timing.packetsPerSend == 0 || index == windowEnd {
                    try Task.checkCancellation()
                    try await connection.send(batch)
                    batch.removeAll(keepingCapacity: true)
                }
            }

            // 等这个窗口的确认。车机对乱序的包会连着回好几条「重传」，收到之后要等到安静再重发，
            // 否则下一次读到的还是旧的重传请求（把它当成又一次失败，重传次数很快用完）。
            var resendFrom: Int?
            var confirmed = false
            let writeDeadline = deadline(after: timing.writeWindowLimit)
            var responseDeadline = writeDeadline
            while !confirmed {
                guard let response = try await nextResponse(connection, stream: &stream, deadline: responseDeadline,
                                                            readTimeout: timing.writeTimeout, events: events) else {
                    if resendFrom != nil { break }
                    throw BLEError.message(
                        "等待车机确认第 \(windowEnd + 1)/\(packetCount) 包超时，未收到有效的写入应答。")
                }
                let acknowledgedIndex = response.payload.count >= 4
                    ? Int(Int32(bitPattern: response.payload.u32le(0))) : nil
                switch response.status {
                case 0:
                    // 先前已明确要求补包时，迟到的成功帧不能撤回重传请求。
                    guard resendFrom == nil else { continue }
                    // 与安卓一致，成功只推进已发送的这一批。返回序号不用于跳包。
                    if let acknowledgedIndex, acknowledgedIndex != windowEnd, !loggedAlternateIndex {
                        loggedAlternateIndex = true
                        events.onStage("TFT Wi-Fi WRITE status=0，返回序号 \(acknowledgedIndex)，本批末序号 \(windowEnd)，按成功应答继续")
                    }
                    confirmed = true
                case 5:
                    let acknowledged = acknowledgedIndex ?? packetIndex - 1
                    guard ((packetIndex - 1)..<windowEnd).contains(acknowledged) else { continue }
                    resendFrom = max(resendFrom ?? packetIndex, acknowledged + 1)
                    responseDeadline = min(writeDeadline, deadline(after: timing.quietAfterResend))
                default:
                    throw BLEError.message("TFT Wi-Fi IAP WRITE 失败：\(TftWiFiOta.statusText(response.status))，"
                        + "packet=\(windowEnd)")
                }
            }
            try Task.checkCancellation()
            if let from = resendFrom {
                guard resends < timing.maxResends else {
                    throw BLEError.message("车机连续 \(timing.maxResends) 次要求重传，放弃（最后要从第 \(from + 1) 包重发）")
                }
                resends += 1
                events.onStage("车机要求重传（\(resends)/\(timing.maxResends)），从第 \(from + 1) 包继续")
                packetIndex = from
                continue
            }
            resends = 0
            packetIndex = windowEnd + 1
            events.onProgress(min(99, packetIndex * 100 / packetCount), packetIndex, packetCount)
        }

        // 兼容不带序号的旧应答：先处理已经收到的旧帧。
        try await drain(connection, stream: &stream, events: events)
    }

    private static func finalize(firmware: Data, connection: TftTcpConnection, stream: TftResponseStream,
                                 timing: Timing, events: Events) async throws {
        var stream = stream
        let packetCount = (firmware.count + TftWiFiOta.packetSize - 1) / TftWiFiOta.packetSize
        // 3. IAP VERIFY（固件里的命令名叫 CRC）：车机对收到的全部内容算 MD5，与 BEGIN 里的一致才通过
        events.onStage(String(format: "传输完成，车机校验固件（IAP CRC 0x%08X）…", ninebotIapChecksum(firmware)))
        let verify = try await exchange(TftWiFiOta.request(command: TftWiFiOta.cmdIapCrc, index: 0,
                                                            payload: Data.le32(ninebotIapChecksum(firmware))),
                                        timeout: timing.verifyTimeout, stage: "TFT Wi-Fi 校验",
                                        connection: connection, stream: &stream, events: events) { response in
            // 原厂 VERIFY 不带序号；跨过清空阶段才到的 WRITE 确认仍须跳过。
            response.payload.count < 4 || (response.status != 0 && response.status != 5)
        }
        guard verify.status == 0 else {
            throw BLEError.message("TFT Wi-Fi 校验失败：\(TftWiFiOta.statusText(verify.status))")
        }

        // 4. IAP RESET：请求车机重启。校验成功与发送重启请求分别报告。
        events.onStage("校验通过，通知车机重启并安装…")
        let reset = TftWiFiOta.request(command: TftWiFiOta.cmdIapReset, index: 0, payload: Data())
        events.onTrace("c", Hex.string(reset))
        do {
            try await connection.send(reset)
        } catch {
            throw BLEError.message("TFT Wi-Fi 校验通过，重启请求未确认：\(error.localizedDescription)")
        }
        try await Task.sleep(nanoseconds: 600_000_000)
        events.onProgress(100, packetCount, packetCount)
        events.onStage("TFT Wi-Fi 写入完成；车机会自动重启并安装，期间不要断电")
    }

    /// 发一帧、等一个应答（BEGIN / VERIFY 用）。
    private static func exchange(_ frame: Data, timeout: TimeInterval, stage: String,
                                 connection: TftTcpConnection, stream: inout TftResponseStream,
                                 events: Events, accepts: (TftWireFrame) -> Bool = { _ in true }) async throws -> TftWireFrame {
        events.onTrace("c", Hex.string(frame))
        try await connection.send(frame)
        let responseDeadline = deadline(after: timeout)
        while let response = try await nextResponse(connection, stream: &stream, deadline: responseDeadline, events: events) {
            if accepts(response) { return response }
        }
        throw BLEError.message("\(stage)：车机没有应答（连接可能已被它断开）")
    }

    /// 在短时间内读掉已到达的应答。带序号的迟到应答仍由 VERIFY 过滤。
    /// 连接已经被车机关掉时直接返回：下一条请求发出去会报出来。
    private static func drain(_ connection: TftTcpConnection, stream: inout TftResponseStream,
                              events: Events) async throws {
        let drainDeadline = deadline(after: 0.05)
        while true {
            try Task.checkCancellation()
            // 同一段 TCP 数据可能携带多条成功应答，先清空已解析的缓存，再等新数据。
            read: while true {
                switch stream.next() {
                case .response(let frame):
                    events.onTrace("d", Hex.string(frame.raw))
                    guard frame.status == 0 else {
                        throw BLEError.message("TFT Wi-Fi IAP WRITE 失败：\(TftWiFiOta.statusText(frame.status))")
                    }
                case .invalid:
                    throw BLEError.message("车机应答的校验和不符，已停止（传输中止，不会安装）")
                case nil:
                    break read
                }
            }
            let timeLeft = drainDeadline - ProcessInfo.processInfo.systemUptime
            guard timeLeft > 0, case .data(let chunk) = await connection.receive(timeout: timeLeft) else { return }
            stream.append(chunk)
        }
    }

    private static func deadline(after interval: TimeInterval) -> TimeInterval {
        ProcessInfo.processInfo.systemUptime + interval
    }

    private static func nextResponse(_ connection: TftTcpConnection, stream: inout TftResponseStream,
                                     deadline: TimeInterval, readTimeout: TimeInterval? = nil,
                                     events: Events) async throws -> TftWireFrame? {
        while true {
            try Task.checkCancellation()
            let timeLeft = deadline - ProcessInfo.processInfo.systemUptime
            guard timeLeft > 0 else { return nil }
            switch stream.next() {
            case .response(let frame):
                events.onTrace("d", Hex.string(frame.raw))
                return frame
            case .invalid:
                throw BLEError.message("车机应答的校验和不符，已停止（传输中止，不会安装）")
            case nil:
                break
            }
            switch await connection.receive(timeout: min(timeLeft, readTimeout ?? timeLeft)) {
            case .data(let chunk):
                stream.append(chunk)
            case .closed(let reason):
                throw BLEError.message("车机断开了连接" + (reason.map { "（\($0)）" } ?? "")
                    + "。如果它正在重启，说明本次传输没有完成，不会安装。")
            case .timeout:
                return nil
            }
        }
    }
}
