import SwiftUI

struct PostFlashStatusView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if let check = model.postFlash {
            Section {
                HStack(alignment: .top, spacing: 12) {
                    if check.pending {
                        ProgressView()
                    } else {
                        Image(systemName: check.outcome == .match ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(check.outcome == .match ? Color.green : Color.orange)
                    }
                    Text(check.message).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
                if check.pending { Button("停止自动核对") { model.cancelPostFlash() } }
                else { Button("关闭核对结果") { model.cancelPostFlash(clear: true) } }
            } header: { Text("刷后版本核对") }
        }
    }
}
