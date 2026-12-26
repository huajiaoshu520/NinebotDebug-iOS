import ActivityKit
import Foundation

@available(iOS 16.2, *)
struct TransferAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let percent: Int
        let stage: String
        let detail: String
        let ended: Bool
    }
    let title: String
}
