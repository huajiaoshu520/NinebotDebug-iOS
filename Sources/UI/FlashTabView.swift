import SwiftUI
import UIKit

struct FlashTabView: View {
    private enum FirmwareBoardTab: String, CaseIterable, Identifiable {
        case dis = "DIS 仪表"
        case tft = "TFT 彩屏"
        var id: String { rawValue }
    }

    @ObservedObject var model: AppModel
    let readingFirmware: FirmwareImportTarget?
    let firmwareImportError: (target: FirmwareImportTarget, message: String)?
    let activeUpdate: ReleaseUpdateBanner?
    let onPickFirmware: (FirmwareImportTarget) -> Void

    #if THEME_STORE
    @State private var selectedTheme: NTMFile?
    #endif
    @State private var selectedBoard: FirmwareBoardTab = .dis
    @State private var showFirmwareChecks = false
    @State private var showProfilePicker = false

    private var firmwareRows: [FirmwareAsset] {
        FirmwareCatalog.assets(for: model.profile)
    }

    private var disFirmwareRows: [FirmwareAsset] {
        firmwareRows.filter { $0.storage != .encryptedTFT }
    }

    private var tftFirmwareRows: [FirmwareAsset] {
        firmwareRows.filter { $0.storage == .encryptedTFT }
    }

    private var verifiedCount: Int {
        firmwareRows.filter { model.checks[$0.fileName] == "OK" }.count
    }

    private var hasCheckFailure: Bool {
        firmwareRows.contains { asset in
            if let status = model.checks[asset.fileName] {
                return status != "OK" && status != "校验中…"
            }
            return false
        }
    }

    private var canUseVehicleControls: Bool {
        model.connected && model.authenticated && model.isOperationIdle
    }

    private func canWrite(_ kind: WriteKind) -> Bool {
        readingFirmware == nil && model.isOperationIdle && model.writeRestriction(kind) == nil
    }

    var body: some View {
        CompatNavigationStack {
            Form {
                if let activeUpdate {
                    Section { activeUpdate }
                }

                vehicleCardSection

                if !model.writingFirmware, model.vehicleSession != nil, let record = model.interruptedWrite {
                    interruptedWriteSection(record)
                }

                if !model.stage.isEmpty {
                    progressSection
                }

                #if THEME_STORE
                PostFlashStatusView(model: model)

                Section {
                    NavigationLink {
                        ThemeUploadView(model: model, file: $selectedTheme)
                    } label: {
                        writeLabel("主题市场与上传", selectedTheme?.name ?? "浏览与预览主题、导入 .ntm 或管理仪表空间",
                                   symbol: "paintpalette.fill", tint: .purple)
                    }
                    .accessibilityIdentifier("themeUploadEntry")
                    .disabled(!model.isOperationIdle || readingFirmware != nil)
                }
                #endif

                profileSection
                firmwareBoardSection
            }
            .navigationTitle(RootView.appTitle)
            .sheet(isPresented: $showProfilePicker) {
                ProfilePickerSheet(selected: model.profile) { profile in
                    model.selectFirmwareProfile(profile)
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if model.connected {
                        Menu {
                            if model.authenticated {
                                Button {
                                    model.loginWithSavedKey()
                                } label: {
                                    Label("重新认证", systemImage: "arrow.clockwise")
                                }
                                .disabled(!model.isOperationIdle)
                            } else {
                                Button {
                                    Task {
                                        do { _ = try await model.client.readIdentity() }
                                        catch { model.alert = AlertState(title: "读取失败", message: error.localizedDescription) }
                                    }
                                } label: {
                                    Label("重新读取身份", systemImage: "person.text.rectangle")
                                }
                                .disabled(!model.isOperationIdle)
                            }
                            if model.hasSavedKey {
                                Button(role: .destructive) {
                                    model.forgetKey()
                                } label: {
                                    Label("删除本机密钥", systemImage: "trash")
                                }
                                .disabled(!model.isOperationIdle)
                            }
                            Divider()
                            Button(role: .destructive) {
                                model.disconnect()
                            } label: {
                                Label("断开连接", systemImage: "bolt.slash")
                            }
                            .disabled(!model.isOperationIdle)
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    } else {
                        Button {
                            model.showScanner()
                        } label: {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                        }
                        .disabled(!model.isOperationIdle)
                        .accessibilityLabel("设备列表")
                    }
                }
            }
        }
    }

    // MARK: - 车辆连接与认证卡片

    private var vehicleCardSection: some View {
        Section {
            if model.connected {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill((model.authenticated ? Color.green : Color.orange).opacity(0.13))
                                .frame(width: 44, height: 44)
                            Image(systemName: model.authenticated ? "checkmark.shield.fill" : "lock.shield.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(model.authenticated ? .green : .orange)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(model.deviceTitle)
                                .font(.headline)
                                .lineLimit(1)
                            if let serial = model.identity?.serial {
                                Text(VehicleModelCatalog.visibleDeviceName(serial))
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            } else {
                                Text(model.status)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 4)

                        StatusPill(
                            text: model.authenticated ? "已认证" : "待认证",
                            color: model.authenticated ? .green : .orange
                        )
                    }

                    if model.identity?.serial != nil {
                        Text(model.status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)

                if !model.authenticated {
                    LabeledRow("车端 / 本机密钥") {
                        Text("\(model.identity?.savedKey == true ? "已存" : "无") / \(model.hasSavedKey ? "Keychain" : "无")")
                            .font(.caption)
                    }

                    Button {
                        model.pair()
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("临时配对")
                                Text("60 秒内按下车辆按键").font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            IconTile(symbol: "key.horizontal", tint: .orange)
                        }
                    }
                    .disabled(model.identity == nil || !model.isOperationIdle)

                    Button {
                        model.loginWithSavedKey()
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("使用本机密钥登录")
                                Text("发送 0x5D 认证帧").font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            IconTile(symbol: "person.badge.key", tint: .accentColor)
                        }
                    }
                    .disabled(!model.hasSavedKey || !model.isOperationIdle)
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.accentColor.opacity(0.11))
                                .frame(width: 44, height: 44)
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("未连接车辆")
                                .font(.headline)
                            Text(model.status)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 4)
                        StatusPill(text: model.scanning ? "扫描中" : "离线", color: model.scanning ? .accentColor : .secondary)
                    }

                    HStack(spacing: 10) {
                        Button {
                            model.startScan()
                        } label: {
                            HStack(spacing: 6) {
                                if model.scanning {
                                    ProgressView().scaleEffect(0.75)
                                } else {
                                    Image(systemName: "magnifyingglass")
                                }
                                Text(model.scanning ? "扫描中…" : "扫描车辆")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.isOperationIdle || model.scanning)

                        if model.lastDeviceID != nil {
                            Button {
                                model.reconnectLast()
                            } label: {
                                Label("直连上次", systemImage: "arrow.triangle.2.circlepath")
                                    .font(.subheadline.weight(.medium))
                                    .padding(.vertical, 4)
                            }
                            .buttonStyle(.bordered)
                            .disabled(!model.isOperationIdle)
                        }
                    }
                }
                .padding(.vertical, 4)

                Button {
                    model.showScanner()
                } label: {
                    Label {
                        Text("从设备列表选择")
                    } icon: {
                        IconTile(symbol: "list.bullet", tint: .secondary)
                    }
                }
                .disabled(!model.isOperationIdle)
            }
        } footer: {
            if !model.connected {
                Text("保持仪表通电，扫描持续 12 秒。右上角可随时打开设备列表。")
            } else if !model.authenticated {
                Text("完成认证后解锁固件写入与车辆调校，更多操作在右上角菜单。")
            }
        }
    }

    // MARK: - 断点续传与进度

    private func interruptedWriteSection(_ record: FirmwareResume) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label("上次写入未完成 · 约 \(record.percent)%", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                Text("\(record.profileName) · \(record.kind.logTitle) · \(record.transport?.rawValue ?? "蓝牙")")
                    .font(.subheadline)
                Text(record.kind.isTFT ? "由仪表确认是否有可用断点，无断点时从头传输。" : "DIS 将从第一包重新传输。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if record.isCustom {
                    Text("请选用相同文件，SHA-256 前缀 \(record.sha256.prefix(16))。")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)

            HStack(spacing: 12) {
                Button("核对并继续") { model.reviewInterruptedWrite() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Spacer()
                Button("忽略记录", role: .destructive) { model.dismissInterruptedWrite() }
                    .buttonStyle(.borderless)
                    .font(.subheadline)
            }
            .disabled(!model.isOperationIdle)
        }
    }

    private var progressSection: some View {
        let t = model.otaTelemetry
        return Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Int(model.progress * 100))%")
                        .font(.title2.bold())
                        .monospacedDigit()
                    if !t.transportLabel.isEmpty {
                        StatusPill(
                            text: t.transportLabel,
                            color: model.writingFirmware ? .accentColor : (model.progress >= 1 ? .green : .secondary)
                        )
                    }
                    Spacer()
                    Text(t.hasData ? "\(t.packetIndex)/\(t.packetCount) 包" : model.progressDetail)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                ProgressView(value: min(1, max(0, model.progress)))

                if t.hasData {
                    HStack(spacing: 8) {
                        telemetryMetricBox(
                            title: "已写入 / 总大小",
                            value: t.formattedSentAndTotal,
                            sub: "\(t.sentBytes) / \(t.totalBytes) B"
                        )
                        telemetryMetricBox(
                            title: "实时速率",
                            value: t.formattedSpeed,
                            sub: "\(t.packetSize) B/包"
                        )
                    }
                    HStack(spacing: 8) {
                        telemetryMetricBox(
                            title: "已耗时 / 剩余",
                            value: "\(t.formattedElapsed) / \(t.etaText)",
                            sub: t.firmwareTitle.isEmpty ? "固件传输" : t.firmwareTitle
                        )
                        telemetryMetricBox(
                            title: "数据包进度",
                            value: "\(t.packetIndex) / \(t.packetCount)",
                            sub: model.writingFirmware ? "前台防息屏中" : "已结束"
                        )
                    }
                }

                Text(model.stage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
        } header: {
            Text(model.writingFirmware ? "实时传输参数" : "传输进度")
        }
    }

    private func telemetryMetricBox(title: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.bold().monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(sub)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.secondary.opacity(0.08))
        )
    }

    // MARK: - 车型与固件校验

    private var profileSection: some View {
        Section {
            Button {
                showProfilePicker = true
            } label: {
                HStack {
                    Label {
                        Text("目标车型")
                    } icon: {
                        IconTile(symbol: "shippingbox", tint: .accentColor)
                    }
                    Spacer()
                    Text(model.profile.rawValue)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("固件型号")
            .accessibilityValue(model.profile.rawValue)
            .disabled(!model.isOperationIdle || readingFirmware != nil)

            if let warning = model.selectedProfileNotice {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .padding(.top, 1)
                    Text(warning)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2)
            }

            DisclosureGroup(isExpanded: $showFirmwareChecks.animation()) {
                if !disFirmwareRows.isEmpty {
                    firmwareGroupHeader(
                        "DIS 仪表固件",
                        symbol: "cpu",
                        tint: .blue,
                        rows: disFirmwareRows
                    )
                    ForEach(disFirmwareRows, id: \.fileName) { asset in
                        firmwareCheckRow(asset)
                    }
                }
                if !tftFirmwareRows.isEmpty {
                    firmwareGroupHeader(
                        "TFT 彩屏固件",
                        symbol: "display",
                        tint: .purple,
                        rows: tftFirmwareRows
                    )
                    TFTVersionRows(model: model, identifier: model.authenticated ? "tft.check.version" : "tft.version") { asset in
                        firmwareCheckRow(asset)
                    }
                }
                Button {
                    model.verifyProfile(force: true)
                } label: {
                    Label("重新校验内置固件", systemImage: "checkmark.shield")
                        .font(.subheadline)
                }
                .disabled(!model.isOperationIdle)
            } label: {
                HStack {
                    Label {
                        Text("内置固件校验")
                    } icon: {
                        IconTile(symbol: "checkmark.shield",
                                 tint: hasCheckFailure ? .red : (verifiedCount == firmwareRows.count ? .green : .secondary))
                    }
                    Spacer()
                    Text(hasCheckFailure ? "有异常" : "\(verifiedCount)/\(firmwareRows.count) 已通过")
                        .font(.caption)
                        .foregroundStyle(hasCheckFailure ? Color.red : Color.secondary)
                }
            }
        } header: {
            Text("车型与校验")
        } footer: {
            if let note = model.profile.manualFirmwareWriteNote {
                Text(note)
            }
        }
    }

    // MARK: - 固件写入（DIS / TFT 分段切换，保持首屏清爽）

    private var firmwareBoardSection: some View {
        Section {
            Picker("固件目标", selection: $selectedBoard.animation(.easeInOut(duration: 0.18))) {
                ForEach(FirmwareBoardTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.preparingTFT || model.writingFirmware || readingFirmware != nil)

            if selectedBoard == .dis {
                disRows
            } else {
                tftRows
            }
        } header: {
            Text(selectedBoard == .dis ? "DIS 仪表写入" : "TFT 彩屏写入 · 板 0x23")
        } footer: {
            if model.authenticated {
                Text(model.selfTestOK == true
                     ? "文件校验通过不代表车型兼容。请核对仪表型号和固件版本，车辆电量须高于 \(FirmwareWriteBattery.cutoff)%。"
                     : "协议自检未通过，写入不可用。请在「设置」中运行协议自检。")
            } else {
                Text("可先选择车型或本地文件，认证后才能写入。")
            }
            if selectedBoard == .tft {
                VStack(alignment: .leading, spacing: 4) {
                    if model.profile == .f2z110max {
                        Text("F2z 110 Max 无内置 TFT，可导入自定义 TFT 文件。")
                    } else if model.profile == .mmax2 {
                        Text(FirmwareCatalog.mmax2TftStockNote)
                        Text(FirmwareCatalog.mmax2TftCardToggle262Note)
                        #if THEME_STORE && !NTM_LOCAL
                        Text("只有标注「八槽主题上传」的测试版支持接收主题，投屏小窗默认开启。两版仅在 QEMU 验证，未验证实车兼容性。")
                        #endif
                        Text("v2.5.17 参考包基于 M3 95C TFT，显示已在 QEMU 验证，MMAX2 110P 实车兼容性待验证。仅限已认证的 1RDA 车辆写入。")
                    } else if model.profile == .mzmix2024 {
                        Text(FirmwareCatalog.mzMixThemeWarning)
                    } else if !model.profile.hasTFT {
                        Text("\(model.profile.rawValue) 无内置 TFT 固件，可导入自定义 TFT 文件。")
                    }
                    Text(model.tftWriteTransport == .wifi
                         ? "Wi-Fi 通道需先连仪表热点，核对固件并确认升级后开始写入。"
                         : "写入前请确认固件适用于这块屏幕。")
                }
            }
        }
    }

    @ViewBuilder
    private var disRows: some View {
        if model.authenticated {
            if let stock = FirmwareCatalog.stock(for: model.profile), case .plainDIS = stock.storage {
                firmwareButton(.disStock, "恢复原厂固件", stock.thirdParty ? stock.label : stock.fileName, symbol: "arrow.down.doc")
            }

            if let speed = FirmwareCatalog.speed(for: model.profile) {
                firmwareButton(.disSpeed, model.profile.disWriteTitle,
                               speed.thirdParty ? "第三方用户上传" : "只改显示限速",
                               symbol: "speedometer")
            }

            if model.profile == .nzmix {
                firmwareButton(.nzmixPurpleStrobe, "写入加速紫色爆闪解25",
                               "NZMIX DIS · 第三方用户上传", symbol: "lightbulb.led")
            }

            if model.profile == .mzmix2024 {
                firmwareButton(.lightingFirmwareV14, "写入 DIS 菜单配套固件 v14 TFT R4", "DIS v601 · 需配套 TFT 实用版 v19.4", symbol: "lightbulb.led")
                firmwareButton(.lightingFirmwareV13, "写入灯效固件 v13", "DIS v601 · 单色功率触发颜色修复", symbol: "lightbulb.led")
                firmwareButton(.lightingFirmwareV12, "写入灯效固件 v12", "DIS v601 · 旧版灯效", symbol: "lightbulb.led")
                firmwareButton(.lightingFirmware, "写入灯效固件 v7", "DIS v601 专用，刷完才有灯光设置", symbol: "lightbulb.led")
            }

            if model.profile.hasRescue {
                firmwareButton(.disRescue, "F2Z 救砖固件", "MZ2024 兼容层，仅限被引导层拒绝时", symbol: "bandage")
            }

            if model.profile.hasVoltageOptions {
                firmwareButton(.disVoltageStock, "原厂 + 时间电压",
                               FirmwareCatalog.voltage(for: model.profile, stock: true)?.fileName,
                               symbol: "clock")
                firmwareButton(.disVoltageUnlock, "显示解锁 + 时间电压",
                               FirmwareCatalog.voltage(for: model.profile, stock: false)?.fileName,
                               symbol: "clock.badge.checkmark")
            }
        } else {
            HStack(spacing: 10) {
                Image(systemName: "lock.fill").foregroundStyle(.secondary)
                Text("认证车辆后解锁 DIS 写入").font(.subheadline).foregroundStyle(.secondary)
            }
        }

        firmwareImportButton(for: .dis)

        if model.authenticated, model.customDIS != nil {
            Button(role: .destructive) {
                model.requestWrite(.customDIS)
            } label: {
                Label("写入自定义 DIS", systemImage: "exclamationmark.triangle")
            }
            .disabled(!canWrite(.customDIS))
            if model.customDIS?.isF2ZLighting == true, let reason = model.writeRestriction(.customDIS) {
                Text(reason).font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    private var tftFirmwareSubtitle: String? {
        switch model.profile {
        case .fz3_110, .fz330, .mzmax2025, .mmax2: return FirmwareCatalog.tftLabel(for: model.profile)
        default: return FirmwareCatalog.tft(for: model.profile)?.fileName
        }
    }

    @ViewBuilder
    private func tftAction(for asset: FirmwareAsset) -> some View {
        let kind = WriteKind.allCases.first {
            $0.isTFT && $0.bundledAsset(for: model.profile)?.fileName == asset.fileName
        }
        switch kind {
        case .tftStock:
            firmwareButton(.tftStock, model.profile == .f2z110 ? "写入临时 TFT 固件" : "恢复 TFT 原厂",
                           tftFirmwareSubtitle, symbol: "rectangle.on.rectangle")
        case .mmax2TftReference:
            firmwareButton(.mmax2TftReference, asset.label, nil, symbol: "rectangle.on.rectangle")
        case .mmax2TftCardToggle:
            firmwareButton(.mmax2TftCardToggle, asset.label, nil, symbol: "pip")
        case .mmax2TftCardToggle262:
            firmwareButton(.mmax2TftCardToggle262, asset.label, "第三方修改版 · 仅在 QEMU 验证", symbol: "pip")
        #if THEME_STORE && !NTM_LOCAL
        case .mmax2TftMarket8_257, .mmax2TftMarket8_262:
            if let kind {
                firmwareButton(kind, asset.label, "第三方 · 仅在 QEMU 验证，未实车验证", symbol: "square.stack.3d.up")
            }
        #endif
        case .mzMixPowerPanel:
            firmwareButton(.mzMixPowerPanel, "写入 TFT 实用版 v19.4", "TFT v341 · 需配套 DIS v14 TFT R4",
                           symbol: "gauge.with.dots.needle.33percent")
        case .tftEva01:
            firmwareButton(.tftEva01, "写入 TFT 初号机 · 二级菜单 18",
                           "v341 · EVA01 · NOS · 第三方主题", symbol: "paintbrush.pointed.fill")
        case .tftEva02:
            firmwareButton(.tftEva02, "写入 TFT 明日香 R4（含菜单）",
                           "v341 · EVA02 · NOS50 · 200ms · 第三方主题", symbol: "paintbrush.fill")
        case .tftChiren:
            firmwareButton(.tftChiren, "写入 TFT 赤刃（含菜单）",
                           "v341 · Chiren · NOS50 · 200ms · 第三方主题", symbol: "flame.fill")
        case .mz3TftEgg:
            firmwareButton(.mz3TftEgg, "写入 TFT 彩蛋版 v607", asset.fileName, symbol: "sparkles")
        default:
            firmwareCheckRow(asset)
        }
    }

    @ViewBuilder
    private var tftRows: some View {
        LabeledRow("传输通道") {
            Picker("TFT 写入通道", selection: $model.tftWriteTransport) {
                ForEach(TftWriteTransport.allCases, id: \.self) { transport in
                    Text(transport.rawValue).tag(transport)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 160)
            .disabled(!model.isOperationIdle)
        }

        if model.authenticated {
            if model.tftWriteTransport == .wifi {
                tftWiFiStatusRow

                Button {
                    model.checkTftWiFiConnection()
                } label: {
                    HStack(spacing: 10) {
                        writeLabel(
                            testingWiFi ? "正在测试连接…" : "检查 TFT Wi-Fi 连接",
                            "连接仪表热点，测试 TCP \(TftWiFiOta.tcpPort) 连通性，不发送固件",
                            symbol: "speedometer",
                            tint: .blue
                        )
                        Spacer(minLength: 6)
                        if testingWiFi {
                            ProgressView().scaleEffect(0.8)
                        }
                    }
                }
                .disabled(!canUseVehicleControls)

                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    writeLabel("本地网络与权限设置", "Wi-Fi 不通时检查本地网络开关", symbol: "gearshape", tint: .secondary)
                }
                .disabled(!model.isOperationIdle)
            }

            TFTVersionRows(model: model) { asset in
                tftAction(for: asset)
            }
        } else {
            HStack(spacing: 10) {
                Image(systemName: "lock.fill").foregroundStyle(.secondary)
                Text("认证车辆后解锁 TFT 写入").font(.subheadline).foregroundStyle(.secondary)
            }
        }

        firmwareImportButton(for: .tft)

        if model.authenticated, model.customTFT != nil {
            Button(role: .destructive) {
                model.requestWrite(.customTFT)
            } label: {
                Label("写入自定义 TFT", systemImage: "exclamationmark.octagon")
            }
            .disabled(!canWrite(.customTFT))
        }
    }

    // MARK: - 辅助方法

    private var testingWiFi: Bool {
        if case .checking = model.tftWiFiLinkState { return !model.preparingTFT && !model.writingFirmware }
        return false
    }

    @ViewBuilder
    private var tftWiFiStatusRow: some View {
        switch model.tftWiFiLinkState {
        case .idle:
            EmptyView()
        case .checking(let message):
            HStack(spacing: 10) {
                ProgressView().scaleEffect(0.85)
                VStack(alignment: .leading, spacing: 2) {
                    Text("正在检测 TFT Wi-Fi 通道")
                        .font(.subheadline.weight(.semibold))
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
        case .connected(let ssid, let host, let report):
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(report != nil ? "上次 TCP 测试通过" : "上次仪表热点连接成功")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.green)
                        Text("\(ssid) · \(host):\(TftWiFiOta.tcpPort)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if let avg = report?.avgMs {
                        StatusPill(text: "\(avg) ms · \(report?.qualityLabel ?? "")", color: .green)
                    }
                }

                if let report, let avg = report.avgMs, let minMs = report.minMs, let maxMs = report.maxMs {
                    HStack(spacing: 8) {
                        telemetryMetricBox(
                            title: "平均连接耗时",
                            value: "\(avg) ms",
                            sub: "质量：\(report.qualityLabel)"
                        )
                        telemetryMetricBox(
                            title: "最小 / 最大",
                            value: "\(minMs) / \(maxMs) ms",
                            sub: "成功 \(report.samples.count)/\(report.attempts)"
                        )
                    }
                    Text(report.testedAt, format: .dateTime.month().day().hour().minute().second())
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    let seq = report.samples.enumerated().map { "#\($0.offset + 1): \($0.element)ms" }.joined(separator: "  ")
                    Text("逐次采样：\(seq)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        case .failed(let message):
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text("上次 TFT Wi-Fi 连接失败")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.red)
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func firmwareGroupHeader(
        _ title: String,
        symbol: String,
        tint: Color,
        rows: [FirmwareAsset]
    ) -> some View {
        let passed = rows.filter { model.checks[$0.fileName] == "OK" }.count
        return HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            Spacer()
            Text("\(passed)/\(rows.count)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.top, 2)
    }

    private func firmwareCheckRow(_ asset: FirmwareAsset) -> some View {
        let check = FirmwareCheckStatus(model.checks[asset.fileName]).presentation
        let label = asset.fileName == FirmwareCatalog.mz3StockTft.fileName
            ? FirmwareCatalog.tftLabel(for: model.profile) ?? asset.label
            : asset.label
        return HStack(spacing: 10) {
            Image(systemName: check.icon)
                .foregroundStyle(check.color)
            Text(label).font(.subheadline)
            Spacer()
            Text(asset.storage == .verificationOnly && check.label == "已校验" ? "哈希已校验" : check.label)
                .font(.caption)
                .foregroundStyle(check.color)
        }
    }

    private func writeLabel(_ title: String, _ subtitle: String?, symbol: String, tint: Color = .accentColor) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } icon: {
            IconTile(symbol: symbol, tint: tint)
        }
    }

    private func firmwareButton(_ kind: WriteKind, _ title: String, _ subtitle: String?, symbol: String) -> some View {
        let reason = model.authenticated && model.selfTestOK == true ? model.writeRestriction(kind) : nil
        let asset = kind.bundledAsset(for: model.profile)
        let checkStatus = asset.flatMap { model.checks[$0.fileName] }
        return Button {
            model.requestWrite(kind)
        } label: {
            HStack(spacing: 10) {
                writeLabel(title, reason ?? subtitle, symbol: symbol)
                Spacer(minLength: 6)
                if asset != nil {
                    FirmwareCheckBadge(status: checkStatus)
                }
            }
        }
        .disabled(!canWrite(kind))
    }

    private func firmwareImportButton(for target: FirmwareImportTarget) -> some View {
        let name = target.rawValue
        let firmware = target == .tft ? model.customTFT : model.customDIS
        return Group {
            Button {
                onPickFirmware(target)
            } label: {
                HStack(spacing: 10) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            if readingFirmware == target {
                                Text("正在读取 \(name) 文件…")
                            } else {
                                Text(firmware.map { "已选 \(name)：\($0.name)" } ?? "导入自定义 \(name) 文件")
                                    .lineLimit(1)
                                if let label = firmware?.knownLabel {
                                    Text("已识别：\(label)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if firmware == nil, let error = firmwareImportError, error.target == target {
                                    Text(error.message)
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                }
                            }
                        }
                    } icon: {
                        IconTile(symbol: "folder", tint: .accentColor)
                    }
                    Spacer(minLength: 6)
                    if let firmware, readingFirmware != target {
                        FirmwareCheckBadge(status: firmware.containerChecked ? "OK" : "容器异常")
                    }
                }
            }
            .disabled(!model.isOperationIdle || readingFirmware != nil)

            if let firmware, readingFirmware != target {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("\(firmware.size) B")
                        Text("·")
                        Text("SHA-256 \(firmware.sha256.prefix(16))…")
                    }
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)

                    Text(firmware.containerStatus)
                        .font(.caption2)
                        .foregroundStyle(firmware.containerChecked ? Color.secondary : Color.orange)

                    if let config = firmware.f2zLighting {
                        Text("\(config.summary) · \(config.displayNote)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if target == .tft, model.authenticated,
                       let reason = model.writeRestriction(.customTFT) {
                        Text(reason)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }
}

private struct ProfilePickerSheet: View {
    let selected: FirmwareProfile
    let onSelect: (FirmwareProfile) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        CompatNavigationStack {
            List {
                ForEach(FirmwareProfile.allCases) { profile in
                    Button {
                        onSelect(profile)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.rawValue)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                Text(profile.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            if profile == selected {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("选择目标车型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        dismiss()
                    }
                }
            }
        }
    }
}

private enum FirmwareCheckStatus: Int {
    case verified, pending, checking, failed

    init(_ result: String?) {
        switch result {
        case "OK": self = .verified
        case nil: self = .pending
        case "校验中…": self = .checking
        default: self = .failed
        }
    }

    var presentation: (icon: String, label: String, color: Color) {
        switch self {
        case .verified: return ("checkmark.circle.fill", "已校验", .green)
        case .pending: return ("clock", "待校验", .secondary)
        case .checking: return ("clock", "校验中…", .secondary)
        case .failed: return ("exclamationmark.circle.fill", "校验失败", .red)
        }
    }
}

/// The header only changes disclosure state. Write actions live in the expanded rows.
private struct TFTVersionRows<Content: View>: View {
    @ObservedObject var model: AppModel
    var identifier = "tft.version"
    @ViewBuilder let row: (FirmwareAsset) -> Content
    @State private var expandedVersion: String?

    var body: some View {
        ForEach(FirmwareCatalog.tftGroups(for: model.profile)) { group in
            let expanded = expandedVersion == group.version
            Button {
                expandedVersion = expanded ? nil : group.version
            } label: {
                header(for: group, expanded: expanded)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("\(identifier).\(group.version)")
            .accessibilityValue(expanded ? "已展开" : "已收起")

            if expanded {
                ForEach(group.assets, id: \.fileName) { asset in
                    row(asset).padding(.leading, 12)
                }
            }
        }
        .onChange(of: model.profile) { _ in expandedVersion = nil }
        .onChange(of: model.vehicleSession) { _ in expandedVersion = nil }
    }

    private func header(for group: TFTVersionGroup, expanded: Bool) -> some View {
        // A failed check must stay visible even when other files pass.
        let result = group.assets.map { FirmwareCheckStatus(model.checks[$0.fileName]) }
            .max { $0.rawValue < $1.rawValue } ?? .pending
        let check = result.presentation
        return HStack(spacing: 10) {
            Image(systemName: check.icon).foregroundStyle(check.color)
                .accessibilityHidden(true)
            Text(group.version.isEmpty ? "其他 TFT 固件" : "TFT v\(group.version)")
                .font(.subheadline.weight(.semibold))
            Spacer(minLength: 0)
            Text("\(group.assets.count) 项 · \(check.label)")
                .font(.caption)
                .foregroundStyle(check.color)
            Image(systemName: expanded ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                .font(.caption2)
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 32)
        .contentShape(Rectangle())
    }
}
