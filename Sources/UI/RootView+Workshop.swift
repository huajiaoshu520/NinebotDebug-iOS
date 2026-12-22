import SwiftUI

extension RootView {
    /// 主题工坊：独立顶层分区（不要求连接 / 认证，纯本机生成）
    @ViewBuilder
    var workshopSection: some View {
        Section {
            NavigationLink {
                WorkshopView(model: model)
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("主题工坊")
                        Text("MZMIX2024 · TFT v341 · 六款主题与自定义壁纸")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                } icon: {
                    IconTile(symbol: "wand.and.stars")
                }
            }
        } footer: {
            Text("可离线预览明日香、初号机、赤刃、绿色、银灰和透明主题，保留原壁纸或选择图片生成 BIN。")
        }
    }
}
