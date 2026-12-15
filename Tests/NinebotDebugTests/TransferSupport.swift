import XCTest
@testable import NinebotDebug

/// 不经过网卡的连接：send 立刻把数据交给车机模型，应答排进收件箱等客户端来取。
/// 一切都是同步确定的，所以同一份输入得到的帧序列可以逐帧和参考实现比对。
final class PipeConnection: TftTcpConnection {
    private let dash: TftMockDash
    private var parser = RequestStream()
    private var inbox: [Data] = []
    private var open = false
    private var deliveredResponses = 0

    /// 把每个应答切成不超过这么多字节的碎片（TCP 不保证按帧到达）
    var fragmentSize: Int?
    /// 每个应答前面塞进这些无关字节
    var garbageBefore: [UInt8] = []
    /// 改坏第一个应答的最后一个字节（校验和）
    var corruptFirstResponse = false
    /// 交付这么多应答之后，后面的全部吞掉
    var muteAfterResponses: Int?
    /// 模拟真实连接可能延迟投递应答。默认按仪表模型的顺序立即投递。
    var transformResponses: ((Data, [Data]) -> [Data])?
    var openError: Error?
    var failingSendCommand: Int?

    private(set) var openedCount = 0
    private(set) var closedByClient = false
    /// 实际收到的请求帧（十六进制），和客户端自己记的 "c" 帧比对
    private(set) var receivedFrames: [String] = []

    /// 帧的 trace（"c" / "d"）只由客户端记：它在发出去和读到应答的时候各记一次，
    /// 顺序和参考实现（同步模型）一致。这里不记，否则同一个应答会记两遍。
    init(dash: TftMockDash) {
        self.dash = dash
    }

    func open() async throws {
        openedCount += 1
        if let openError { throw openError }
        guard !dash.closed else { throw BLEError.message("连不上车机（模拟：车机没有在听）") }
        open = true
    }

    func send(_ data: Data) async throws {
        guard open else { throw BLEError.message("连接没有打开") }
        parser.append(data)
        while let frame = parser.next() {
            if frame.u8(5) == failingSendCommand {
                throw BLEError.message("模拟发送失败")
            }
            // 车机断开之后发来的数据等于没被读走（和真机的 TCP 一样：发得出去，但没人处理）
            guard !dash.closed else { return }
            receivedFrames.append(Hex.string(frame).lowercased())
            let responses = dash.onFrame(frame)
            for response in transformResponses?(frame, responses) ?? responses {
                if let muteAfterResponses, deliveredResponses >= muteAfterResponses {
                    continue
                }
                deliveredResponses += 1
                var pieces: [Data] = [response]
                if let fragmentSize, fragmentSize > 0 {
                    pieces = stride(from: 0, to: response.count, by: fragmentSize).map {
                        response.slice($0, min(response.count, $0 + fragmentSize))
                    }
                }
                if !garbageBefore.isEmpty { inbox.append(Data(garbageBefore)) }
                for (position, var piece) in pieces.enumerated() {
                    if corruptFirstResponse, position == pieces.count - 1, !piece.isEmpty {
                        piece[piece.startIndex + piece.count - 1] ^= 0xFF
                        corruptFirstResponse = false
                    }
                    inbox.append(piece)
                }
            }
        }
    }

    func receive(timeout: TimeInterval?) async -> TftTcpChunk {
        if !inbox.isEmpty { return .data(inbox.removeFirst()) }
        if dash.closed { return .closed(nil) }
        guard let timeout else { return .closed(nil) }
        let nanoseconds = UInt64(max(0, timeout) * 1_000_000_000)
        try? await Task.sleep(nanoseconds: nanoseconds)
        return .timeout
    }

    func close() {
        open = false
        closedByClient = true
    }
}

/// 一次传输的记录：阶段、进度、每一帧。onTrace 会在 transfer 所在的线程上被调用，所以加锁。
final class TransferRun {
    private let lock = NSLock()
    private(set) var stages: [String] = []
    private(set) var progress: [(percent: Int, done: Int, total: Int)] = []
    private(set) var events: [[String]] = []

    /// 测试里超时都缩短；「重传后等多久算安静」缩到 50 ms
    var timing: TftWiFiOTAClient.Timing = {
        var timing = TftWiFiOTAClient.Timing()
        timing.beginTimeout = 2
        timing.writeTimeout = 2
        timing.verifyTimeout = 2
        timing.quietAfterResend = 0.05
        return timing
    }()

    var sentFrames: [String] { events.filter { $0[0] == "c" }.map { $0[1] } }
    var receivedFrames: [String] { events.filter { $0[0] == "d" }.map { $0[1] } }
    var resendRounds: Int { stages.filter { $0.contains("要求重传") }.count }

    var clientEvents: TftWiFiOTAClient.Events {
        let run = self
        return TftWiFiOTAClient.Events(
            onStage: { text in run.record { $0.stages.append(text) } },
            onProgress: { percent, done, total in run.record { $0.progress.append((percent, done, total)) } },
            onTrace: { direction, hex in run.record { $0.events.append([direction, hex.lowercased()]) } }
        )
    }

    private func record(_ update: (TransferRun) -> Void) {
        lock.lock()
        update(self)
        lock.unlock()
    }

    /// 与 scripts/wifi_ota_reference.py 的 digest_of 同式
    var digest: String {
        lock.lock()
        defer { lock.unlock() }
        return sha256Hex(Data(events.map { $0[0] + $0[1] + "\n" }.joined().utf8))
    }
}

/// 测试固件和参考输出（Tests/NinebotDebugTests/Fixtures/wifi_ota_golden.json）。
enum Reference {
    /// 与 wifi_ota_reference.py 的 lcg_bytes 同式：两种语言各自生成同样的字节。
    static func lcg(_ count: Int, seed: UInt32) -> Data {
        var x = seed
        var output = Data(count: count)
        output.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            for i in 0..<count {
                x = x &* 1103515245 &+ 12345
                raw[i] = UInt8((x >> 16) & 0xFF)
            }
        }
        return output
    }

    /// 头 16 字节换成原厂 OTA 包的 D2X5 包头开头，其余是伪随机数。
    static func firmware(count: Int, seed: UInt32 = 1, header: Bool = true) -> Data {
        var data = lcg(count, seed: seed)
        if header, count >= 16 {
            data.replaceSubrange(0..<16, with: Hex.data("44325835112233445566778800000001"))
        }
        return data
    }

    struct Scenario: Decodable {
        let name: String
        let size: Int
        let seed: Int?
        let window: Int
        let cutAfter: Int?
        let eventCount: Int
        let digest: String
        let md5: String
        let crc: String
        let events: [[String]]?

        enum CodingKeys: String, CodingKey {
            case name, size, seed, window, digest, md5, crc, events
            case cutAfter = "cut_after"
            case eventCount = "event_count"
        }
    }

    struct FullSize: Decodable {
        let size: Int
        let seed: Int
        let packets: Int
        let eventCount: Int
        let digest: String

        enum CodingKeys: String, CodingKey {
            case size, seed, packets, digest
            case eventCount = "event_count"
        }
    }

    struct Fixture: Decodable {
        let scenarios: [Scenario]
        let vectors: [String: String]
        let fullSize: FullSize

        enum CodingKeys: String, CodingKey {
            case scenarios, vectors
            case fullSize = "full_size"
        }
    }

    static let fixture: Fixture = try! load()

    private static func load() throws -> Fixture {
        let bundle = Bundle(for: PipeConnection.self)
        let url = try XCTUnwrap(
            bundle.url(forResource: "wifi_ota_golden", withExtension: "json", subdirectory: "Fixtures"),
            "测试包里找不到 Fixtures/wifi_ota_golden.json"
        )
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }
}
