import SwiftUI
import ImageIO

struct ThemeMarketView: View {
    let choose: (NTMFile) -> Void
    @State private var library = MarketLibrary()
    @State private var coverGeneration: Int?
    @State private var submissions: [MarketTheme] = []
    @State private var repository = (try? MarketCatalog.decode(MarketCatalog.seed("index"))) ?? []
    @State private var featured = MarketCatalog.featured
    @State private var saved = Set<String>()
    @State private var fetching = false
    @State private var notice = ""
    @State private var search = ""
    private enum Scope { case all, submissions, offline }
    @State private var scope: Scope = .all
    @Environment(\.dismiss) private var dismiss

    private var entries: [MarketTheme] {
        MarketCatalog.merged(featured: featured, repository: repository, submissions: submissions)
    }

    private var matches: [MarketTheme] {
        entries.filter { row in
            if scope == .submissions && row.source != .submissions { return false }
            if scope == .offline && !saved.contains(row.sha256) && row.bundled == nil { return false }
            return search.isEmpty || "\(row.name) \(row.author) \(row.id)".localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    Picker("范围", selection: $scope) {
                        Text("全部主题").tag(Scope.all)
                        Text("社区投稿").tag(Scope.submissions)
                        Text("可离线使用").tag(Scope.offline)
                    }.pickerStyle(.segmented)
                    if !notice.isEmpty { Text(notice).font(.caption).foregroundStyle(.secondary) }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                let rows = matches
                if rows.isEmpty {
                    if fetching && scope == .submissions {
                        ProgressView("正在加载社区投稿…")
                    } else if search.isEmpty && scope == .submissions {
                        Text("暂无社区投稿，可下拉刷新。").foregroundStyle(.secondary)
                    } else {
                        Text("没有匹配的主题").foregroundStyle(.secondary)
                    }
                }
                ForEach(rows) { row in
                    NavigationLink {
                        MarketDetail(theme: row, library: library, saved: $saved) { file in
                            choose(file)
                            dismiss()
                        }.id(row.sha256)
                    } label: {
                        HStack(spacing: 14) {
                            cover(row)
                            VStack(alignment: .leading, spacing: 6) {
                                Text(verbatim: row.name).font(.headline).lineLimit(2)
                                Text(verbatim: row.author).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                HStack(spacing: 6) {
                                    if row.source == .submissions {
                                        Text("投稿").fontWeight(.medium).foregroundStyle(.indigo)
                                    }
                                    Text(row.sizeText)
                                    if NTMFile.market2Digests.contains(row.sha256) {
                                        Text("需 MKT2").foregroundStyle(.indigo)
                                    } else if row.bundled != nil {
                                        Text("内置").foregroundStyle(.blue)
                                    } else if saved.contains(row.sha256) {
                                        Text("已下载").foregroundStyle(.green)
                                    }
                                }.font(.caption).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 5)
                    }
                    .accessibilityIdentifier("theme-\(row.id)")
                }
                Section {
                    Link("仓库主题与作者说明", destination: URL(string: "https://github.com/Boos4721/MiOSFlasher/tree/main/themes")!)
                    Link("参考主题来源", destination: URL(string: "https://github.com/ampm801031-ux/ninebot-tft-miui-firmware/releases/tag/v1.7.0")!)
                } footer: {
                    Text("社区投稿来自 MiOS 用户，下载校验后可离线预览。选用主题后仍需单独确认上传。")
                }
            }
            .navigationTitle("主题市场")
            .searchable(text: $search, prompt: "搜索主题或作者")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .cancellationAction) {
                    if fetching { ProgressView() }
                    else { Button { Task { await refresh() } } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("刷新目录") }
                }
            }
            .refreshable { await refresh() }
        }
        .navigationViewStyle(.stack)
        .task {
            if let prior = try? await library.entries(refresh: false) { repository = prior }
            submissions = (try? await library.entries(refresh: false, source: .submissions)) ?? []
            saved = await library.downloaded(entries)
            coverGeneration = await MarketCoverCache.shared.generation
            await refresh()
        }
        .task(id: preloadIDs) {
            guard let token = coverGeneration, scope != .offline else { return }
            await MarketCoverCache.shared.preload(entries, generation: token)
        }
    }

    private var preloadIDs: [String] {
        guard let token = coverGeneration, scope != .offline else { return [] }
        return [String(token)] + entries.compactMap { entry in
            entry.previewURL.map { $0.absoluteString + entry.sha256 }
        }
    }

    @MainActor private func refresh() async {
        guard !fetching else { return }
        fetching = true
        defer { fetching = false }
        notice = ""
        let store = library
        await withTaskGroup(of: (MarketSource, [MarketTheme]?).self) { group in
            for source in MarketSource.allCases {
                group.addTask { (source, try? await store.entries(refresh: true, source: source)) }
            }
            var failures: [String] = []
            for await (source, items) in group {
                guard !Task.isCancelled else { return }
                if let items {
                    switch source {
                    case .repository: repository = items
                    case .submissions: submissions = items
                    }
                    saved = await library.downloaded(entries)
                } else {
                    failures.append(source == .submissions ? "社区投稿" : "仓库主题")
                    notice = failures.joined(separator: "、") + "暂未更新，已保留可用内容。"
                }
            }
        }
    }

    private func cover(_ theme: MarketTheme) -> some View {
        let color: Color = theme.isLocal ? .blue : (theme.id.hasPrefix("ktm") ? .orange : .indigo)
        return ZStack {
            LinearGradient(colors: [color.opacity(0.78), color.opacity(0.24)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: theme.isLocal ? "gauge" : "speedometer").font(.title).foregroundStyle(.white)
            if let url = theme.bundledCover,
               let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
            } else if let token = coverGeneration, theme.previewURL != nil {
                MarketCoverImage(theme: theme, generation: token, online: scope != .offline)
            }
        }
        .frame(width: 112, height: 63).clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityHidden(true)
    }
}

private struct MarketCoverImage: View {
    let theme: MarketTheme
    let generation: Int
    let online: Bool
    @State private var thumbnail: CGImage?

    var body: some View {
        ZStack {
            if let thumbnail {
                Image(decorative: thumbnail, scale: 1).resizable().aspectRatio(contentMode: .fit)
            }
        }
        .task(id: "\(generation)-\(online)-\(theme.previewURL?.absoluteString ?? "")-\(theme.sha256)") {
            thumbnail = nil
            let image = await MarketCoverCache.shared.image(theme, generation: generation, online: online)
            if !Task.isCancelled { thumbnail = image }
        }
    }
}

private struct MarketDetail: View {
    let theme: MarketTheme
    let library: MarketLibrary
    @Binding var saved: Set<String>
    let choose: (NTMFile) -> Void
    @State private var file: NTMFile?
    @State private var preview = false
    @State private var loading = false
    @State private var message = ""
    @State private var attempt = 0

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: theme.name).font(.title2.bold())
                    Text(verbatim: "\(theme.author)  ·  \(theme.sizeText)").font(.subheadline).foregroundStyle(.secondary)
                    Text(verbatim: theme.description).font(.callout).fixedSize(horizontal: false, vertical: true)
                }.padding(.vertical, 6)
                if loading {
                    HStack { ProgressView(); Text("正在读取并校验主题…") }
                } else if let file {
                    Button { preview = true } label: {
                        Label("交互预览", systemImage: "play.rectangle.fill")
                    }.accessibilityIdentifier("previewMarketTheme")
                    Button { choose(file) } label: {
                        Label("选用此主题", systemImage: "checkmark.circle")
                    }.accessibilityIdentifier("selectMarketTheme")
                    ThemeSceneSummary(scenes: file.scenes)
                    if file.requiresMarket2 {
                        Label("需要 MKT2 商店八槽版。可在上传页刷新槽位，查看仪表接收端版本。", systemImage: "info.circle")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if file.manual8Incompatibility != nil {
                        Label("支持商店八槽版 MKT1 和 MKT2。", systemImage: "checkmark.circle")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    Button { attempt += 1 } label: {
                        Label("下载并校验", systemImage: "arrow.down.circle")
                    }.accessibilityIdentifier("downloadMarketTheme")
                }
                if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(.secondary) }
            } footer: {
                Text("选用后返回上传页。仪表仍需手动开启接收并单独确认上传。")
            }

            Section("文件信息") {
                if theme.source == .submissions {
                    Label("MiOS 社区投稿", systemImage: "person.2")
                }
                Text(verbatim: "版本  \(theme.version)")
                Text(verbatim: "作者标注的适用版本  \(theme.firmware)")
                VStack(alignment: .leading, spacing: 4) {
                    Text("SHA-256").font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: theme.sha256).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }
                Text(verbatim: theme.license).font(.footnote).foregroundStyle(.secondary)
                if theme.bundled == nil && saved.contains(theme.sha256) {
                    Button("移除本机下载", role: .destructive) {
                        Task {
                            do {
                                try await library.remove(theme)
                                saved.remove(theme.sha256)
                                file = nil
                                message = "已从本机移除，仪表槽位不受影响。"
                            } catch { message = error.localizedDescription }
                        }
                    }.disabled(loading)
                }
            }
        }
        .navigationTitle("主题详情")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) {
            guard attempt > 0 || theme.bundled != nil || saved.contains(theme.sha256) else { return }
            loading = true
            defer { loading = false }
            do {
                let verified = try await library.load(theme)
                try Task.checkCancellation()
                file = verified
                if theme.bundled == nil { saved.insert(theme.sha256) }
                message = "SHA-256、CRC32 和 NTM1 文件校验通过。"
            } catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
        .sheet(isPresented: $preview) {
            if let file { NTMPreviewView(data: file.data, name: theme.name) }
        }
    }
}

struct ThemeSceneSummary: View {
    let scenes: NTMFile.Scenes

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(scenes.description, systemImage: "film")
                .font(.subheadline.weight(.medium))
            if scenes.bmwCharge {
                Text("R7 文件包含主表和开机动画。双圆表充电页和设置样式由对应的 MKT2 RAW 动效固件提供。仅更新 App 不会改变旧仪表的显示。")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if scenes.boot || scenes.charge {
                Text("本项目的开机和充电主题需要仪表端 MKT2 动效版。旧版也显示 MKT2，仅更新 App 无法开启动效。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !scenes.bmwCharge && (!scenes.boot || !scenes.charge) {
                Text("主题未包含的画面沿用仪表默认显示。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
