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
                        Text("MZMIX2024 · TFT v341 · Menu8 自定义壁纸")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                } icon: {
                    IconTile(symbol: "wand.and.stars")
                }
            }
        } footer: {
            Text("可离线预览明日香、初号机、赤刃和绿色模板，选择壁纸后生成和保存 BIN。")
        }
    }
}
