import Foundation

/// 两种 TFT 传输都只在 BEGIN 已获确认、还有数据要发时开放停止。
/// 主线程先关闭停止入口，再检查最后一刻的取消请求，之后才允许校验和重启。
enum TftPacketTransfer {
    static func run(
        hasPackets: Bool,
        onTransferStart: @MainActor () -> Void,
        onFinalizing: @MainActor () -> Void,
        onCancel: @Sendable () -> Void,
        sendPackets: () async throws -> Void
    ) async throws {
        do {
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                if hasPackets { await onTransferStart() }
                try Task.checkCancellation()
                try await sendPackets()
                try Task.checkCancellation()
                await onFinalizing()
                try Task.checkCancellation()
            } onCancel: {
                onCancel()
            }
        } catch {
            // 取消时关闭传输会唤醒正在等待的 I/O，优先报告用户停止而非连接故障。
            try Task.checkCancellation()
            throw error
        }
    }
}
