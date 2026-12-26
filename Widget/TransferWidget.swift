import ActivityKit
import SwiftUI
import WidgetKit

@main
struct TransferWidget: Widget {
    private let accent = Color(red: 0.23, green: 0.85, blue: 0.79)
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TransferAttributes.self) { context in
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label(context.attributes.title, systemImage: "arrow.up.circle.fill").font(.headline)
                    Spacer()
                    percent(context)
                }
                bar(context)
                HStack {
                    Text(stateTitle(context)).font(.subheadline.bold())
                    Spacer()
                    Text(context.state.detail).font(.caption).lineLimit(1)
                }
            }
            .padding().foregroundStyle(.white).activityBackgroundTint(Color(red: 0.05, green: 0.09, blue: 0.14))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.title, systemImage: "arrow.up.circle.fill").font(.subheadline.bold()).foregroundStyle(accent)
                }
                DynamicIslandExpandedRegion(.trailing) { percent(context) }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 10) {
                        bar(context)
                        HStack {
                            Text(stateTitle(context)).font(.subheadline.bold())
                            Spacer()
                            Text(context.state.detail).font(.caption).lineLimit(1)
                        }
                    }.padding(.horizontal, 6)
                }
            } compactLeading: {
                Image(systemName: "arrow.up.circle.fill").foregroundStyle(accent)
            } compactTrailing: {
                percent(context).font(.caption2)
            } minimal: {
                ProgressView(value: Double(context.state.percent), total: 100).progressViewStyle(.circular).tint(accent)
            }
        }
    }
    private func stateTitle(_ context: ActivityViewContext<TransferAttributes>) -> String {
        context.isStale && !context.state.ended ? "请核对传输状态" : context.state.stage
    }
    private func percent(_ context: ActivityViewContext<TransferAttributes>) -> some View {
        Text("\(context.state.percent)%").monospacedDigit().bold().foregroundStyle(accent)
    }
    private func bar(_ context: ActivityViewContext<TransferAttributes>) -> some View {
        ProgressView(value: Double(context.state.percent), total: 100).tint(accent)
    }
}
