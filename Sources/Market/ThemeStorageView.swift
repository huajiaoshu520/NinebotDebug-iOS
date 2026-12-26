import SwiftUI

struct ThemeStorageView: View {
    let catalog: MTHCatalog?
    let enabled: Bool
    let run: (ThemeAction) -> Void

    @State private var pending: MTHCatalog?
    @State private var confirming = false
    @State private var expanded = false

    var body: some View {
        Section {
            Button { run(.storage) } label: {
                Label("读取存储空间", systemImage: "internaldrive")
            }
            .disabled(!enabled)
            if let catalog {
                if let stats = catalog.storage {
                    summary(stats)
                    if let entries = stats.entries { listing(entries) }
                    if stats.canClean {
                        Button(role: .destructive) {
                            pending = catalog
                            confirming = true
                        } label: {
                            Label("清理主题残留", systemImage: "trash")
                        }
                        .disabled(!enabled)
                    }
                } else {
                    metric("槽位主题合计", bytes: catalog.slots.reduce(0) { $0 + $1.size })
                    if catalog.storageRequested {
                        Text("仪表未返回有效的存储统计，可能不支持此功能。只能合计已安装的主题大小，无法核实剩余空间。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("仪表存储空间")
        } footer: {
            Text("读取不会修改文件。上传单个主题的大小上限与仪表剩余空间分别计算。")
        }
        .alert("清理主题残留？", isPresented: $confirming, presenting: pending) { expected in
            Button("取消", role: .cancel) { pending = nil }
            Button("确认清理", role: .destructive) {
                pending = nil
                guard enabled, catalog == expected, expected.storage?.canClean == true else { return }
                run(.cleanStorage(expected))
            }
        } message: { expected in
            if let stats = expected.storage {
                Text("仪表将删除未被槽位引用的旧主题副本和临时文件，共 \(stats.orphanFiles) 项，约 \(size(stats.orphanBytes))。清理后无法恢复，请确认没有待续传的主题。")
            }
        }
        .onChange(of: catalog) { _ in
            pending = nil
            confirming = false
            expanded = false
        }
    }

    @ViewBuilder
    private func summary(_ stats: ThemeStorage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("可用 \(size(stats.freeBytes))").font(.headline)
            ProgressView(value: stats.usedFraction)
                .accessibilityLabel("已用空间")
            Text("已用 \(size(stats.usedBytes))，总容量 \(size(stats.totalBytes))")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        metric("主题目录（\(stats.miosFiles) 项）", bytes: stats.miosBytes)
        metric("主题残留（\(stats.orphanFiles) 项）", bytes: stats.orphanBytes)
        if stats.reclaimedFiles > 0 || stats.reclaimedBytes > 0 {
            Label("已清理 \(stats.reclaimedFiles) 项，回收 \(size(stats.reclaimedBytes))", systemImage: "checkmark.circle")
                .font(.footnote).foregroundColor(.green)
        } else if stats.orphanFiles > 0 && !stats.canClean {
            Text("如需清理，请先重新读取并核对存储空间。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func listing(_ entries: [ThemeStorage.Entry]) -> some View {
        DisclosureGroup(isExpanded: $expanded) {
            if entries.isEmpty {
                Text("目录为空").foregroundStyle(.secondary)
            }
            ForEach(entries) { entry in
                HStack {
                    Image(systemName: entry.isDirectory ? "folder" : "doc").foregroundStyle(.secondary)
                    Text(verbatim: entry.name).lineLimit(2).truncationMode(.middle)
                    Spacer()
                    if !entry.isDirectory {
                        Text(verbatim: size(entry.size)).foregroundStyle(.secondary)
                    }
                }
                .font(.footnote)
            }
        } label: {
            Label("查看主题文件（只读）", systemImage: "folder")
        }
    }

    private func metric(_ label: String, bytes: Int) -> some View {
        HStack {
            Text(verbatim: label)
            Spacer()
            Text(verbatim: size(bytes)).monospacedDigit().foregroundStyle(.secondary)
        }
        .font(.subheadline)
    }

    private func size(_ bytes: Int) -> String {
        bytes == 0 ? "0 B" : ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
