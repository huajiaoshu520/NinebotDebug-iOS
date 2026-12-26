import Foundation
import ActivityKit

/// One local activity at a time. Keep filenames, network names and identifiers off the lock screen.
@MainActor
final class TransferLive {
    private var updateBlock: ((Int, String, String, Bool) -> Void)?
    private var last: TimeInterval = -.infinity
    private var progress = 0

    static func closeInterrupted() {
        if #available(iOS 16.2, *) {
            for prior in Activity<TransferAttributes>.activities {
                let old = prior.content.state.percent
                let state = TransferAttributes.ContentState(percent: old, stage: "传输状态未知", detail: "返回 App 核对结果", ended: true)
                Task { await prior.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .immediate) }
            }
        }
    }

    func start(_ title: String) {
        guard #available(iOS 16.2, *), ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = TransferAttributes.ContentState(percent: 0, stage: "开始传输", detail: "请保持 App 在前台", ended: false)
        guard let activity = try? Activity.request(attributes: TransferAttributes(title: title),
            content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(60)), pushType: nil) else { return }
        var previous: Task<Void, Never>?
        updateBlock = { percent, stage, detail, done in
            let content = ActivityContent(state: TransferAttributes.ContentState(percent: percent, stage: stage, detail: detail, ended: done),
                                          staleDate: done ? nil : Date().addingTimeInterval(60))
            let prior = previous
            previous = Task {
                await prior?.value
                if done {
                    await activity.end(content, dismissalPolicy: .after(Date().addingTimeInterval(30)))
                } else {
                    await activity.update(content)
                }
            }
        }
    }

    func report(_ percent: Int, _ stage: String, detail: String = "请保持 App 在前台") {
        guard updateBlock != nil else { return }
        let value = max(progress, min(99, percent))
        let now = ProcessInfo.processInfo.systemUptime
        if value < 99 && now - last < 1.5 || value == 99 && progress == 99 { return }
        last = now
        progress = value
        updateBlock?(value, stage, detail, false)
    }

    func finish(success: Bool, message: String) {
        updateBlock?(success ? 100 : progress, message, success ? "打开 App 查看核对结果" : "打开 App 查看详情", true)
        updateBlock = nil
    }
}
