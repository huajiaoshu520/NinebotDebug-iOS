import SwiftUI
import UniformTypeIdentifiers

struct ThemeUploadView: View {
    @ObservedObject var model: AppModel
    @Binding var file: NTMFile?
    @State private var info = ""
    @State private var market = false
    @State private var preview = false
    @State private var picking = false
    @State private var sending: Task<Void, Never>?
    @State private var percent: Int?
    @State private var recovery: ThemeHotspotRecovery?
    @State private var pending: ThemeAction?
    @State private var catalog: MTHCatalog?
    @State private var activate = false
    @State private var removing: MTHSlot?
    @State private var manualRetry: (VehicleSession, ManualTftHotspot)?
    @Environment(\.scenePhase) private var scenePhase
    @State private var jobID = UUID()

    private var enabled: Bool {
        sending == nil && model.vehicleSession != nil && model.isOperationIdle && model.postFlash?.pending != true
    }

    var body: some View {
        Form {
            Section {
                Button { market = true } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "paintpalette.fill")
                            .font(.title2).foregroundStyle(.white)
                            .frame(width: 46, height: 46)
                            .background(LinearGradient(colors: [.indigo, .purple], startPoint: .topLeading,
                                                       endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("主题市场").font(.headline).foregroundStyle(.primary)
                            Text("浏览、下载和模拟预览").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
                    }.padding(.vertical, 4)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("openMarket")
                .disabled(sending != nil)
            }
            if model.vehicleSession == nil {
                Section {
                    Label("可以先选择 .ntm 文件。请返回首页连接车辆并完成认证，再上传主题或管理槽位。", systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section {
                #if !NTM_LOCAL
                if model.profile == .mmax2 {
                    Text("MMAX2 110P 的八槽测试版位于「刷机 → TFT」对应版本分组。原厂版和仅有小窗开关的版本不支持主题上传。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                #endif
                Text("停车挂 P 挡，在仪表「设置 → 接收主题」按右键开启接收。操作完成后按左键停止接收。")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("刷新主题槽位") { start(.refresh) }.disabled(!enabled)
            } header: { Text("接收仪表") }
            .disabled(sending != nil)

            if sending != nil || !info.isEmpty {
                Section {
                    if let percent {
                        ProgressView(value: Double(percent), total: 100) {
                            Text(percent == 100 ? "已核对主题槽位" : "传输进度  \(percent)%")
                        }
                    }
                    if !info.isEmpty { Text(info).font(.footnote) }
                    if sending != nil {
                        Button("取消操作", role: .cancel) { sending?.cancel() }
                    }
                }
            }

            Section {
                Button(file?.name ?? "选择 .ntm 文件") {
                    picking = true
                }
                if let selected = file {
                    Button { preview = true } label: {
                        Label("预览所选主题", systemImage: "play.rectangle")
                    }.accessibilityIdentifier("previewSelected")
                    if selected.previewOnly {
                        Text(NTMFile.previewOnlyReason).font(.footnote).foregroundStyle(.orange)
                    } else if selected.manual8Incompatibility != nil && catalog?.marketReceiver != true {
                        Text("此主题需要商店兼容版仪表。传输前会自动核对，旧八槽版仅可预览。")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                }
                if let selected = file, selected.usesNeedleSmoothing {
                    Label("主表使用平滑指针，早期八槽仪表不支持。支持此功能的仪表可以继续用原文件。", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if selected.hasVerifiedAlternative {
                        Button("使用兼容副本") {
                            do {
                                let copy = try selected.compatibleCopy()
                                file = copy
                                info = "已选择兼容副本。双指针直接跟随读数，原文件保留。开机动画取决于仪表支持。"
                                model.appendLog("[NTM] 已选择并校验兼容副本，\(copy.data.count) 字节")
                            } catch { info = error.localizedDescription }
                        }
                        .accessibilityIdentifier("useCompatibleTheme")
                    }
                }
                Toggle("上传后启用", isOn: $activate)
                Button("上传到仪表") {
                    if let file { start(.upload(file, activate)) }
                }.disabled(!enabled || file == nil || file?.previewOnly == true)
            } header: { Text("上传主题") }
            footer: {
                Text("先连接仪表热点，点「确认上传」后才会发送主题。请保持 App 在前台。短时断线可在本次接收中续传，仪表会自动分配槽位。")
            }
            .disabled(sending != nil)
            ThemeStorageView(catalog: catalog, enabled: enabled, run: { start($0) })
            if let catalog { slots(catalog) }
        }
        .navigationTitle("主题市场与上传")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $market) {
            ThemeMarketView { selected in
                file = selected
                info = "已选择「\(selected.name)」，未上传。"
                model.appendLog("[NTM] 已选择商店主题，文件校验通过")
            }
        }
        .sheet(isPresented: $preview) {
            if let file { NTMPreviewView(data: file.data, name: file.name) }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
            file = nil
            do {
                let selected = try NTMFile(url: result.get())
                file = selected
                model.appendLog("[NTM] 文件校验通过，\(selected.data.count) 字节，主表指令 10=\(selected.usesNeedleSmoothing)")
                info = "文件校验通过  ·  \(selected.data.count) 字节"
            } catch {
                model.appendLog("[NTM] 未导入主题文件")
                info = error.localizedDescription
            }
        }
        .sheet(item: $recovery, onDismiss: {
            // 等手动连接页完全关闭再显示确认框，避免同时呈现 sheet 和 alert。
            defer { pending = nil; manualRetry = nil }
            guard let (session, manual) = manualRetry, session == model.vehicleSession,
                  let action = pending else {
                model.awaitingThemeRetry = false
                if pending != nil { info = "已取消连接，未发送主题或槽位操作。" }
                return
            }
            start(action, manual: manual)
        }) { request in
            TftManualHotspotView(hotspot: request.hotspot,
                                 failureMessage: request.localizedDescription,
                                 localNetworkDenied: false,
                                 onContinue: { verification in
                guard recovery?.id == request.id, pending != nil else { return }
                do {
                    let manual = try request.confirmed(verification, for: model.vehicleSession)
                    manualRetry = (request.session, manual)
                } catch { info = error.localizedDescription }
                recovery = nil
            }, onUseBluetooth: nil, themeAction: pending?.label)
        }
        .onDisappear {
            sending?.cancel()
            if recovery == nil {
                manualRetry = nil
                model.awaitingThemeRetry = false
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background {
                manualRetry = nil
                if sending != nil { model.appendLog("[NTM] App 已进入后台，停止当前操作") }
                sending?.cancel()
            }
        }
        .onChange(of: model.vehicleSession) { _ in
            if sending != nil { model.appendLog("[NTM] 蓝牙认证会话已变化，停止当前操作") }
            reset()
        }
    }

    private func slots(_ list: MTHCatalog) -> some View {
        Section {
            if list.marketReceiver {
                Label("已识别商店八槽版", systemImage: "checkmark.seal").foregroundStyle(.green)
            }
            if list.active == 255 {
                Label("内置主题使用中", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button("恢复内置主题") { start(.select(255, list)) }
            }
            ForEach(0..<8, id: \.self) { id in
                if let item = list.slots.first(where: { $0.id == id }) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(id + 1)  \(item.title.isEmpty ? item.slug : item.title)").lineLimit(2)
                            Text("\(item.slug) · \(item.size) B").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if id == list.active {
                            Text("使用中").foregroundStyle(.green).font(.footnote)
                        } else {
                            Menu {
                                Button("启用") { start(.select(id, list)) }
                                Button("删除", role: .destructive) { removing = item }
                            } label: {
                                Image(systemName: "ellipsis.circle").frame(width: 42, height: 36)
                            }.accessibilityLabel("管理槽位 \(id + 1)")
                        }
                    }
                } else {
                    Text("\(id + 1)  空槽位").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("主题槽位   \(list.slots.count)/8  ·  \(list.transport.rawValue)")
        } footer: {
            Text("单个主题上限 \(list.limit) 字节，可用数量取决于仪表剩余空间。删除正在使用的主题前，请先切换到其他主题。")
        }
        .disabled(!enabled)
        .alert(item: $removing) { item in
            let action = ThemeAction.delete(item, list)
            return Alert(title: Text(action.label + "？"), message: Text("删除后需要重新上传。"),
                         primaryButton: .destructive(Text("删除")) { start(action) },
                         secondaryButton: .cancel(Text("取消")))
        }
    }

    private func reset() {
        sending?.cancel()
        recovery = nil
        pending = nil
        removing = nil
        manualRetry = nil
        activate = false
        catalog = nil
        percent = nil
        info = ""
    }

    @MainActor private func start(_ action: ThemeAction, manual: ManualTftHotspot? = nil) {
        guard enabled, let session = model.vehicleSession else {
            if manual != nil {
                model.awaitingThemeRetry = false
                info = "当前连接正忙或已改变，请重新核对仪表后重试。"
            }
            return
        }
        let token = UUID()
        jobID = token
        info = "正在连接仪表热点…"
        sending = Task { @MainActor in
            defer { sending = nil; percent = nil }
            if manual != nil { model.awaitingThemeRetry = false }
            do {
                let result = try await model.runThemeAction(action, session: session, manual: manual,
                    reconnect: { n, limit in
                        guard jobID == token, sending != nil, model.vehicleSession == session else { return }
                        info = n == 0 ? "已核对断点，正在续传…" : "正在重连仪表 \(n)/\(limit)，请保持接收页打开。"
                    }) { pct in
                    guard jobID == token, sending != nil, model.vehicleSession == session else { return }
                    if percent != pct {
                        percent = pct
                        info = pct == 100 ? "请保持接收页面打开。" : "正在上传主题…"
                    }
                }
                try Task.checkCancellation()
                guard model.vehicleSession == session else { return }
                catalog = result
                let current = result.active == 255 ? "内置主题" : "槽位 \(result.active + 1)"
                if result.storageRequested && result.storage == nil {
                    info = "已读取槽位，仪表未返回有效的存储统计。"
                } else {
                    info = "\(action.label)已完成。当前使用\(current)。"
                }
            } catch is CancellationError {
                guard model.vehicleSession == session else { return }
                if Task.isCancelled {
                    catalog = nil
                    info = "已取消。请在仪表上核对当前状态。"
                } else {
                    info = "已取消，未发送主题或槽位操作。"
                }
            } catch let saved as MTHSavedInactive {
                guard !Task.isCancelled, model.vehicleSession == session else { return }
                catalog = saved.catalog
                info = saved.localizedDescription
            } catch let retry as ThemeHotspotRecovery {
                guard !Task.isCancelled, model.vehicleSession == session else { return }
                info = "请手动连接并核对仪表热点。"
                model.awaitingThemeRetry = true
                pending = action
                recovery = retry
            } catch {
                guard model.vehicleSession == session else { return }
                catalog = nil
                info = Task.isCancelled ? "已取消。请在仪表上核对当前状态。" : error.localizedDescription
            }
        }
    }
}
