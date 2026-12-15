import Foundation
import Network

// TFT 的 Wi-Fi 刷写通道：仪表 Wi-Fi 热点上的 TCP 服务器（192.168.1.1:16868），明文 5A A5 协议，
// 128 字节一包、一个窗口确认一次。这个文件是帧格式、应答解析和 TCP 连接；
// 传输的状态机在 TftWiFiOTAClient.swift。仪表一侧的行为按原厂 AP 固件读出，
// 记录在 scripts/wifi_ota_reference.py，单元测试逐帧比对它生成的参考帧序列。

/// 帧格式和常量。
enum TftWiFiOta {
    static let tcpPort = 16868
    static let packetSize = 128
    static let defaultWindow = 128

    static let srcApp = 0x3E
    static let dstTft = 0x23
    static let cmdIapBegin = 7
    static let cmdIapWrite = 8
    static let cmdIapCrc = 9
    static let cmdIapReset = 10
    static let cmdResponse = 0x0B

    /// 帧校验和：frame[from..<to] 逐字节求和取反（proto_checksum_calc，安卓 writeFrame 同式）。
    static func checksum(_ frame: Data, from: Int, to: Int) -> UInt16 {
        var sum: UInt32 = 0
        frame.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for index in from..<to { sum &+= UInt32(raw[index]) }
        }
        return UInt16(truncatingIfNeeded: ~sum)
    }

    /// 请求帧：5A A5 len 3E 23 cmd index payload… 校验和(2 字节，小端)。
    static func request(command: Int, index: Int, payload: Data) -> Data {
        precondition(payload.count <= 0x80, "com_proto_header_check 只接受 len <= 0x80")
        var frame = Data(capacity: payload.count + 9)
        frame.append(contentsOf: [0x5A, 0xA5, UInt8(payload.count), UInt8(srcApp), UInt8(dstTft),
                                  UInt8(command), UInt8(index)])
        frame.append(payload)
        let value = checksum(frame, from: 2, to: frame.count)
        frame.append(UInt8(value & 0xFF))
        frame.append(UInt8(value >> 8))
        return frame
    }

    /// IAP 应答里 status 的含义（ota_begin_process / ota_trans_process / ota_verify_process）。
    static func statusText(_ status: Int) -> String {
        switch status {
        case 1: return "固件太大，车机不接受"
        case 3: return "车机写入存储失败"
        case 4: return "写入会话已被车机中止（车辆在移动，或车机已退出升级模式）"
        case 5: return "车机要求重传"
        case 7: return "车机不认识这个固件包的包头（车机会重启，不会安装）"
        case 8: return "校验失败：车机收到的内容与发出的不一致，已放弃安装"
        case 9: return "车辆不在静止状态（车速需低于 1 km/h）"
        case 11: return "车机拒绝 TFT 写入（状态 11）"
        default: return "车机返回 status=\(status)"
        }
    }
}

/// 线上的一整帧（请求或应答）：7 字节头 + payload + 2 字节校验和。
/// 应答帧的第 6 字节是 status，所以这里叫 status；请求帧的同一位置是 index。
struct TftWireFrame: Equatable {
    let raw: Data
    let source: Int
    let destination: Int
    let command: Int
    let index: Int
    let payload: Data

    var status: Int { index }

    /// com_proto_header_check + proto_checksum_is_ok；长度或校验和不对返回 nil。
    init?(_ bytes: Data) {
        guard bytes.count >= 9, bytes.u8(0) == 0x5A, bytes.u8(1) == 0xA5 else { return nil }
        let length = bytes.u8(2)
        guard length <= 0x80, bytes.count == length + 9 else { return nil }
        guard TftWiFiOta.checksum(bytes, from: 2, to: 7 + length) == bytes.u16le(7 + length) else { return nil }
        raw = bytes
        source = bytes.u8(3)
        destination = bytes.u8(4)
        command = bytes.u8(5)
        index = bytes.u8(6)
        payload = bytes.slice(7, 7 + length)
    }
}

/// TCP 是字节流：在这里找 5A A5、按 len 取整帧。只交出「板 0x23 → 手机、命令 0x0B」的应答，
/// 其它来源的帧跳过；长度对但校验和不对的帧当作 .invalid 交出去（安卓版在这一步抛异常）。
struct TftResponseStream {
    enum Outcome: Equatable {
        case response(TftWireFrame)
        case invalid
    }

    private var buffer = Data()

    mutating func append(_ chunk: Data) {
        buffer.append(chunk)
    }

    mutating func next() -> Outcome? {
        while true {
            while buffer.count >= 2, !(buffer.u8(0) == 0x5A && buffer.u8(1) == 0xA5) {
                buffer.removeFirst()
            }
            if buffer.count == 1 {
                if buffer.u8(0) != 0x5A { buffer.removeAll() }
                return nil
            }
            guard buffer.count >= 3 else { return nil }
            let length = buffer.u8(2)
            // com_proto_header_check：len > 0x80 不是帧头，跳过这一个字节继续找
            guard length <= 0x80 else {
                buffer.removeFirst()
                continue
            }
            let total = length + 9
            guard buffer.count >= total else { return nil }
            let candidate = Data(buffer.prefix(total))
            buffer.removeFirst(total)
            guard let frame = TftWireFrame(candidate) else { return .invalid }
            guard frame.source == TftWiFiOta.dstTft, frame.destination == TftWiFiOta.srcApp,
                  frame.command == TftWiFiOta.cmdResponse else { continue }
            return .response(frame)
        }
    }
}

/// IAP BEGIN 的应答 payload：{版本 3, window u16, resume i32}（ota_begin_response）。
struct TftBeginAck: Equatable {
    let window: Int
    /// -1 = 从头传；否则是车机已经收好的最后一个包的序号，下一包从 resumeIndex + 1 开始
    let resumeIndex: Int

    init(payload: Data) {
        self.init(window: Self.window(from: payload), resumeIndex: Self.resumeIndex(from: payload))
    }

    init(window: Int, resumeIndex: Int) {
        self.window = window
        self.resumeIndex = resumeIndex
    }

    private static func window(from payload: Data) -> Int {
        var size = payload.count >= 3 ? payload.u16le(1) : TftWiFiOta.defaultWindow
        if size <= 0 || size > 255 { size = TftWiFiOta.defaultWindow }
        return size
    }

    private static func resumeIndex(from payload: Data) -> Int {
        payload.count >= 7 ? Int(Int32(bitPattern: payload.u32le(3))) : -1
    }
}

// MARK: - 连接

enum TftTcpChunk: Equatable {
    case data(Data)
    /// 对端关闭了连接，或连接出错；reason 是给用户看的原因（可能为空）
    case closed(String?)
    /// 这次等待超时。数据不会丢，下一次 receive 还能取到
    case timeout
}

/// 手机与车机之间的一条 TCP 连接。测试里换成不经过网卡的实现。
protocol TftTcpConnection: AnyObject {
    /// 连接；失败时抛错，错误信息直接给用户看。
    func open() async throws
    /// 发一段数据（交给协议栈就算完成）。
    func send(_ data: Data) async throws
    func receive(timeout: TimeInterval?) async -> TftTcpChunk
    func close()
}

/// 等待方可以带超时地取数据，超时不丢数据：取不到就空手返回，数据来了留给下一次。
/// 所有可变状态都在 lock 里；等待方的超时由 timerQueue 上的 DispatchWorkItem 触发。
private final class InboundBuffer {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<TftTcpChunk, Never>
    }

    private let lock = NSLock()
    private let timerQueue = DispatchQueue(label: "com.reawork.ninebot.tftwifi.timeout")
    private var chunks: [Data] = []
    private var waiters: [Waiter] = []
    private var timers: [UUID: DispatchWorkItem] = [:]
    private var closed = false
    private var closeReason: String?

    func push(_ data: Data) {
        lock.lock()
        let waiter: Waiter? = waiters.isEmpty ? nil : waiters.removeFirst()
        if let waiter {
            timers.removeValue(forKey: waiter.id)?.cancel()
        } else {
            chunks.append(data)
        }
        lock.unlock()
        waiter?.continuation.resume(returning: .data(data))
    }

    func close(reason: String?) {
        lock.lock()
        guard !closed else {
            lock.unlock()
            return
        }
        closed = true
        closeReason = reason
        let pending = waiters
        waiters.removeAll()
        let works = Array(timers.values)
        timers.removeAll()
        lock.unlock()
        for work in works { work.cancel() }
        for waiter in pending { waiter.continuation.resume(returning: .closed(reason)) }
    }

    func next(timeout: TimeInterval?) async -> TftTcpChunk {
        let id = UUID()
        let timer = timeout.map { interval in
            DispatchWorkItem { [weak self] in self?.timedOut(id) }
        }
        return await withCheckedContinuation { (continuation: CheckedContinuation<TftTcpChunk, Never>) in
            lock.lock()
            if !chunks.isEmpty {
                let chunk = chunks.removeFirst()
                lock.unlock()
                continuation.resume(returning: .data(chunk))
                return
            }
            if closed {
                let reason = closeReason
                lock.unlock()
                continuation.resume(returning: .closed(reason))
                return
            }
            waiters.append(Waiter(id: id, continuation: continuation))
            if let timer { timers[id] = timer }
            lock.unlock()
            if let timer, let timeout {
                timerQueue.asyncAfter(deadline: .now() + timeout, execute: timer)
            }
        }
    }

    private func timedOut(_ id: UUID) {
        lock.lock()
        guard let index = waiters.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return
        }
        let waiter = waiters.remove(at: index)
        timers.removeValue(forKey: id)
        lock.unlock()
        waiter.continuation.resume(returning: .timeout)
    }
}

/// App 里用的连接：Network.framework 的 TCP。
/// 由 iOS 为仪表的局域网地址选路。实车观察到，强制限定 Wi-Fi 网卡时 TCP 可能一直等待。
/// 可变状态只在 queue 上读写（inbound 自己有锁），所以标成 Sendable：状态回调和收包回调都是 @Sendable 的。
final class NetworkTcpConnection: TftTcpConnection, @unchecked Sendable {
    private let host: NWEndpoint.Host
    private let port: NWEndpoint.Port
    private let parameters: NWParameters
    private let connectTimeout: TimeInterval
    private let sendTimeout: TimeInterval
    private let queue = DispatchQueue(label: "com.reawork.ninebot.tftwifi", qos: .userInitiated)
    private let inbound = InboundBuffer()
    private var connection: NWConnection?
    private var connectTimer: DispatchWorkItem?
    private var opened = false
    private var closed = false
    private var failureReason: String?
    private var localNetworkDenied = false

    init(host: String, port: Int = TftWiFiOta.tcpPort,
         connectTimeout: TimeInterval = 8, sendTimeout: TimeInterval = 20) {
        self.host = NWEndpoint.Host(host)
        self.port = NWEndpoint.Port(rawValue: UInt16(clamping: port)) ?? 16868
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = max(1, Int(connectTimeout.rounded()))
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.allowLocalEndpointReuse = true
        self.parameters = parameters
        self.connectTimeout = connectTimeout
        self.sendTimeout = sendTimeout
    }

    func open() async throws {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await openSocket()
        } onCancel: {
            self.close()
        }
    }

    private func openSocket() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                guard !self.closed else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                guard self.connection == nil, !self.opened else {
                    continuation.resume(throwing: BLEError.message("这条连接已经用过了"))
                    return
                }
                let connection = NWConnection(host: self.host, port: self.port, using: self.parameters)
                self.connection = connection
                let address = "\(self.host):\(self.port)"
                var settled = false
                let settle: (Result<Void, Error>) -> Void = { result in
                    guard !settled else { return }
                    settled = true
                    self.connectTimer?.cancel()
                    self.connectTimer = nil
                    switch result {
                    case .success:
                        self.opened = true
                        continuation.resume()
                    case .failure(let error):
                        continuation.resume(throwing: error)
                    }
                }
                connection.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        guard !settled else { return }
                        self.failureReason = nil
                        self.localNetworkDenied = false
                        settle(.success(()))
                        self.receiveLoop(connection)
                    case .waiting(.posix(.ECANCELED)), .failed(.posix(.ECANCELED)):
                        settle(.failure(CancellationError()))
                        connection.cancel()
                    case .waiting(let error):
                        // 没有路由、没有「本地网络」权限时会一直停在这里：记下原因，等超时再报错
                        self.failureReason = Self.describe(error)
                        self.localNetworkDenied = self.localNetworkDenied
                            || connection.currentPath?.unsatisfiedReason == .localNetworkDenied
                            || Self.isPermissionError(error)
                    case .failed(let error):
                        self.failureReason = Self.describe(error)
                        self.localNetworkDenied = self.localNetworkDenied || Self.isPermissionError(error)
                        let reason = self.failureReason ?? ""
                        self.inbound.close(reason: reason)
                        settle(.failure(self.connectFailure(address, reason: reason, path: connection.currentPath)))
                        connection.cancel()
                    case .cancelled:
                        let reason = self.failureReason ?? ""
                        self.inbound.close(reason: reason)
                        settle(.failure(CancellationError()))
                        connection.stateUpdateHandler = nil
                    default:
                        break
                    }
                }
                connection.start(queue: self.queue)
                let work = DispatchWorkItem {
                    if self.failureReason == nil { self.failureReason = "超时" }
                    settle(.failure(self.connectFailure(address, reason: self.failureReason ?? "超时",
                                                        path: connection.currentPath)))
                    connection.cancel()
                }
                self.connectTimer = work
                self.queue.asyncAfter(deadline: .now() + self.connectTimeout, execute: work)
            }
        }
    }

    private func connectFailure(_ address: String, reason: String, path: NWPath?) -> Error {
        if localNetworkDenied || path?.unsatisfiedReason == .localNetworkDenied {
            return TftWiFiOTAClient.ConnectionError.localNetworkDenied
        }
        return TftWiFiOTAClient.ConnectionError.unavailable(
            "连不上车机 \(address)\(reason.isEmpty ? "" : "（\(reason)）")。"
                + "请确认 iPhone 已加入车机的 Wi-Fi 热点，并允许 App 访问本地网络。")
    }

    private static func isPermissionError(_ error: NWError) -> Bool {
        guard case .posix(let code) = error else { return false }
        return code == .EPERM || code == .EACCES
    }

    private static func describe(_ error: NWError) -> String {
        switch error {
        case .posix(let code):
            switch code {
            case .EPERM, .EACCES: return "没有本地网络权限"
            case .ENETDOWN: return "网络路径不可用，Network is down（\(code.rawValue)）"
            case .ENETUNREACH, .EHOSTUNREACH, .ENETRESET: return "仪表网络路径不可达（\(code.rawValue)）"
            case .ECONNREFUSED: return "车机没有开 Wi-Fi 刷写服务（端口被拒绝）"
            case .ETIMEDOUT: return "超时"
            case .ECANCELED: return "已取消"
            default: return code.rawValue == 0 ? "" : "网络错误 \(code.rawValue)"
            }
        case .dns(let code): return "地址错误 \(code)"
        case .tls(let status): return "TLS 错误 \(status)"
        // 新的 SDK 还会加 case（iOS 26 的 wifiAware），这里一律用系统的描述
        default: return error.localizedDescription
        }
    }

    private func receiveLoop(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty { self.inbound.push(data) }
            if let error, self.failureReason == nil { self.failureReason = Self.describe(error) }
            if isComplete || error != nil {
                self.inbound.close(reason: self.failureReason)
                return
            }
            self.receiveLoop(connection)
        }
    }

    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard let connection = self.connection, self.opened else {
                    continuation.resume(throwing: BLEError.message("车机连接已关闭"))
                    return
                }
                var settled = false
                let settle: (Error?) -> Void = { error in
                    guard !settled else { return }
                    settled = true
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                }
                connection.send(content: data, completion: .contentProcessed { error in
                    if let error {
                        if self.failureReason == nil { self.failureReason = Self.describe(error) }
                        settle(BLEError.message("发送失败：车机断开了连接（可能已重启）"))
                    } else {
                        settle(nil)
                    }
                })
                // 车机停止接收（不再读 socket）时 send 不会返回：到时间就断开，免得界面一直停在写入中
                let work = DispatchWorkItem {
                    guard !settled else { return }
                    settle(BLEError.message("发送超时：车机停止接收数据"))
                    connection.cancel()
                }
                self.queue.asyncAfter(deadline: .now() + self.sendTimeout, execute: work)
            }
        }
    }

    func receive(timeout: TimeInterval?) async -> TftTcpChunk {
        return await inbound.next(timeout: timeout)
    }

    func close() {
        queue.async {
            self.closed = true
            self.connection?.cancel()
            self.connection = nil
            self.inbound.close(reason: self.failureReason)
        }
    }
}
