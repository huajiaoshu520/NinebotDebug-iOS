import Darwin
import Foundation

enum MTHTransport: String, Sendable {
    case udp = "UDP", tcp = "TCP"
}

protocol MTHChannel: AnyObject {
    var transport: MTHTransport { get }
    func exchange(_ request: Data, timeout: TimeInterval) throws -> Data
    func close()
}

/// MTH1 主题服务。由一个后台任务串行使用，取消任务即可中断轮询。
final class MTHSocket: MTHChannel {
    static let themePort: UInt16 = 16869
    private static let magicAndVersion: [UInt8] = [0x4d, 0x54, 0x48, 0x31, 1]
    private static let frameSize = 24...1200
    private static var now: TimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    private enum Failure: LocalizedError {
        case address, wifi, closed, timeout, framing, io(Int32)

        var errorDescription: String? {
            switch self {
            case .address: return "仪表主题服务的局域网地址无效。"
            case .wifi: return "无法使用 Wi-Fi 接口，请确认已连接仪表热点。"
            case .closed: return "仪表主题连接已断开。"
            case .timeout: return "等待仪表主题服务应答超时。"
            case .framing: return "仪表主题消息格式或长度异常。"
            case .io(let code): return "仪表主题通信失败（网络错误 \(code)）。"
            }
        }
    }

    let transport: MTHTransport
    private var fd: Int32 = -1

    convenience init(host: String, transport: MTHTransport) throws {
        var ip = in_addr()
        guard !host.utf8.contains(0), inet_pton(AF_INET, host, &ip) == 1 else { throw Failure.address }
        let value = UInt32(bigEndian: ip.s_addr)
        let local = value >> 24 == 10 || value >> 20 == 0xac1 ||
            value >> 16 == 0xc0a8 || value >> 16 == 0xa9fe
        guard local, value & 255 != 0, value & 255 != 255 else { throw Failure.address }
        try self.init(ip: ip, port: Self.themePort, transport: transport, interface: "en0")
    }

    #if DEBUG
    convenience init(loopbackPort: UInt16, transport: MTHTransport) throws {
        try self.init(ip: in_addr(s_addr: INADDR_LOOPBACK.bigEndian),
                      port: loopbackPort, transport: transport, interface: "lo0")
    }
    #endif

    private init(ip: in_addr, port: UInt16, transport: MTHTransport, interface: String) throws {
        self.transport = transport
        try Task.checkCancellation()
        fd = socket(AF_INET, transport == .udp ? SOCK_DGRAM : SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.io(errno) }
        do {
            var index = if_nametoindex(interface)
            guard index != 0, setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &index,
                                         socklen_t(MemoryLayout.size(ofValue: index))) == 0 else { throw Failure.wifi }
            var on: Int32 = 1
            guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
                  setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on,
                             socklen_t(MemoryLayout.size(ofValue: on))) == 0 else { throw Failure.io(errno) }
            var peer = sockaddr_in()
            peer.sin_family = sa_family_t(AF_INET)
            peer.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            peer.sin_addr = ip
            peer.sin_port = port.bigEndian
            let size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let result = withUnsafePointer(to: &peer) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, size) }
            }
            if result != 0 {
                guard errno == EINPROGRESS else { throw Failure.io(errno) }
                try waitFor(Int16(POLLOUT), until: Self.now + 2.5)
                var code: Int32 = 0
                var length = socklen_t(MemoryLayout.size(ofValue: code))
                guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &code, &length) == 0 else { throw Failure.io(errno) }
                guard code == 0 else { throw Failure.io(code) }
            }
        } catch {
            close()
            throw error
        }
    }

    deinit { close() }

    func close() {
        guard fd >= 0 else { return }
        Darwin.close(fd)
        fd = -1
    }

    private func waitFor(_ events: Int16, until deadline: TimeInterval) throws {
        var p = pollfd(fd: fd, events: events, revents: 0)
        while true {
            try Task.checkCancellation()
            let remaining = deadline - Self.now
            guard remaining > 0 else { throw Failure.timeout }
            let ms = Int32(min(50, ceil(remaining * 1000)))
            let n = poll(&p, 1, ms)
            if n < 0 {
                if errno == EINTR { continue }
                throw Failure.io(errno)
            }
            if n == 0 { continue }
            // 对端断开前可能已发出最后一帧，此时仍应读完缓冲区。
            guard p.revents & events != 0 else { throw Failure.closed }
            return
        }
    }

    private func write(_ bytes: Data, until deadline: TimeInterval) throws {
        try bytes.withUnsafeBytes { buffer in
            var sent = 0
            while sent < buffer.count {
                try waitFor(Int16(POLLOUT), until: deadline)
                let n = Darwin.send(fd, buffer.baseAddress!.advanced(by: sent), buffer.count - sent, 0)
                if n < 0 {
                    if errno == EINTR || errno == EAGAIN { continue }
                    throw Failure.io(errno)
                }
                guard n > 0, transport == .tcp || n == buffer.count else { throw Failure.closed }
                sent += n
            }
        }
    }

    private func read(_ count: Int, until deadline: TimeInterval) throws -> Data {
        var data = Data(count: count)
        let length = try data.withUnsafeMutableBytes { buffer -> Int in
            var received = 0
            repeat {
                try waitFor(Int16(POLLIN), until: deadline)
                let n = Darwin.recv(fd, buffer.baseAddress!.advanced(by: received), count - received, 0)
                if n < 0 {
                    if errno == EINTR || errno == EAGAIN { continue }
                    throw Failure.io(errno)
                }
                if transport == .udp { return n }
                guard n > 0 else { throw Failure.closed }
                received += n
            } while received < count
            return received
        }
        data.count = length
        return data
    }

    private func reply(to request: Data, until deadline: TimeInterval) throws -> Data {
        while true {
            let response: Data
            switch transport {
            case .udp:
                // 多读一字节，避免把超长数据报截断后当作合法消息。
                response = try read(Self.frameSize.upperBound + 1, until: deadline)
            case .tcp:
                let prefix = try read(4, until: deadline)
                let count = prefix.reversed().reduce(0) { $0 << 8 | Int($1) }
                guard Self.frameSize.contains(count) else { throw Failure.framing }
                response = try read(count, until: deadline)
            }
            // 先核对请求序号与操作。响应的槽位可能由仪表分配，状态码交由上层处理。
            guard Self.frameSize.contains(response.count), response.starts(with: Self.magicAndVersion),
                  response[5] == request[5] | 0x80, response[8..<12] == request[8..<12] else { continue }
            return response
        }
    }

    func exchange(_ request: Data, timeout: TimeInterval) throws -> Data {
        try Task.checkCancellation()
        guard fd >= 0 else { throw Failure.closed }
        guard timeout.isFinite, timeout > 0 else { throw Failure.timeout }
        guard Self.frameSize.contains(request.count), request.starts(with: Self.magicAndVersion) else {
            throw Failure.framing
        }
        let packet = Data(request)
        let deadline = Self.now + timeout
        if transport == .tcp {
            var length = UInt32(packet.count).littleEndian
            var framed = withUnsafeBytes(of: &length) { Data($0) }
            framed.append(packet)
            do {
                try write(framed, until: deadline)
                return try reply(to: packet, until: deadline)
            } catch {
                // 超时可能发生在半帧，禁止在同一字节流上继续发包。
                close()
                throw error
            }
        }

        // FS_STAT slot 1 mutates storage. Its response may be lost after cleanup.
        if packet[5] == 48 && packet[6] == 1 {
            try write(packet, until: deadline)
            return try reply(to: packet, until: deadline)
        }
        let probe = packet[5] == 1 && timeout <= 1.2
        let flash = [UInt8(18), 32, 33].contains(packet[5])
        let interval = probe ? 0.6 : (flash ? 2.8 : 0.75)
        for _ in 0..<(probe ? 2 : 5) {
            let end = min(deadline, Self.now + interval)
            // 超时重发同一份数据报，使用同一个请求序号。
            try write(packet, until: end)
            do {
                return try reply(to: packet, until: end)
            } catch Failure.timeout {
                if Self.now >= deadline { break }
            }
        }
        throw Failure.timeout
    }
}
