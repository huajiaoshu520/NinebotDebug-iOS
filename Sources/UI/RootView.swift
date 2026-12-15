import SwiftUI
import UIKit

struct RootView: View {
    private enum FirmwareImportTarget: String, Identifiable {
        case dis = "DIS"
        case tft = "TFT"

        var id: String { rawValue }
    }

    @ObservedObject var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("dismissedReleaseUpdate") private var dismissedRelease = ""
    @State private var availableUpdate: ReleaseUpdate?
    @State private var nextUpdateCheck: Date = .distantPast
    @State private var firmwareImportTarget: FirmwareImportTarget?
    @State private var readingFirmware: FirmwareImportTarget?
    @State private var firmwareImportError: (target: FirmwareImportTarget, message: String)?
    @State private var showPowerDiagnostic = false
    @State private var showPowerPeak = false

    private let installedVersion = AppVersion(
        version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
        build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    )
    var body: some View {
        NavigationStack {
            Form {
                if !model.busy, let update = availableUpdate, update.tagName != dismissedRelease,
                   let version = AppVersion(tag: update.tagName), let url = update.releaseURL {
                    Section { updateBanner(update, version: version, url: url) }
                }
                connectionSection
                authSection
                writeSection
                tftSection
                if model.profile == .mz3_30 {
                    mz3Section
                        .disabled(!model.canUseMz3Display)
                }
                lightSection
                if model.profile == .mzmix2024 {
                    throttleLightSection
                    extraSection
                }
                if model.busy || !model.stage.isEmpty {
                    progressSection
                }
                logSection
                aboutSection
            }
            .navigationTitle("No.9调试")
            .alert(item: $model.alert) { state in
                if let action = state.action {
                    return Alert(title: Text(state.title), message: Text(state.message),
                                 primaryButton: .default(Text(action.label), action: action.run),
                                 secondaryButton: .cancel(Text("取消")))
                }
                return Alert(title: Text(state.title), message: Text(state.message), dismissButton: .default(Text("好")))
            }
            .onAppear { model.verifyProfile() }
            .onChange(of: model.profile) { _ in model.verifyProfile() }
            .onChange(of: scenePhase) { phase in
                if phase == .background { model.stopPowerPolling() }
            }
        }
        .tint(.accentColor)
        .preferredColorScheme(model.appearance.colorScheme)
        .alert(item: $model.confirm) { state in
            Alert(
                title: Text(state.title),
                message: Text(state.message),
                primaryButton: state.destructive
                    ? .destructive(Text(state.confirmLabel)) { state.onConfirm() }
                    : .default(Text(state.confirmLabel)) { state.onConfirm() },
                secondaryButton: .cancel(Text("取消"))
            )
        }
        .sheet(isPresented: $model.showScanSheet) {
            ScanSheet(model: model)
        }
        .sheet(item: $firmwareImportTarget) { target in
            DocumentPicker { url in
                if let url { readFirmware(url, target: target) }
                firmwareImportTarget = nil
            }
        }
        .sheet(item: $model.tftHotspotRecovery) { recovery in
            TftManualHotspotView(hotspot: recovery.hotspot, failureMessage: recovery.failureMessage,
                                 localNetworkDenied: recovery.localNetworkDenied,
                                 onContinue: recovery.onContinue, onUseBluetooth: recovery.onUseBluetooth)
        }
        .fullScreenCover(isPresented: $model.showDisclaimer) {
            DisclaimerView(
                onAccept: { model.acceptDisclaimer() },
                onCancel: { model.showDisclaimer = false },
                colorScheme: model.appearance.colorScheme
            )
        }
        .task(id: scenePhase) {
            guard scenePhase == .active, let installedVersion, Date() >= nextUpdateCheck else { return }
            do {
                let update = try await ReleaseUpdate.check(newerThan: installedVersion)
                try Task.checkCancellation()
                availableUpdate = update
                nextUpdateCheck = Date().addingTimeInterval(60 * 60)
            } catch {
                if !Task.isCancelled {
                    nextUpdateCheck = Date().addingTimeInterval(5 * 60)
                }
            }
        }
    }

    private func updateBanner(_ update: ReleaseUpdate, version: AppVersion, url: URL) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("发现新版本 \(version.label)")
                    .font(.subheadline.weight(.semibold))
                if let installedVersion {
                    Text("当前 \(installedVersion.label)")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Link("更新", destination: url)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .accessibilityHint("打开 GitHub 发布页")
            Button {
                dismissedRelease = update.tagName
            } label: {
                Image(systemName: "xmark")
                    .foregroundStyle(Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("关闭此版本的更新提醒")
        }
    }

    // MARK: - 步骤头

    private func stepHeader(_ index: Int, _ title: String, done: Bool, current: Bool) -> some View {
        HStack(spacing: 6) {
            ZStack {
                Circle().fill(done ? Color.green : (current ? Color.accentColor : Color.secondary.opacity(0.22)))
                if done {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                } else {
                    Text("\(index)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(current ? .white : .secondary)
                }
            }
            .frame(width: 18, height: 18)
            Text(title)
        }
        .textCase(nil)
    }

    // MARK: - ① 连接

    private var connectionSection: some View {
        Section {
            if model.connected {
                LabeledContent("车辆", value: model.deviceTitle)
                if let serial = model.identity?.serial {
                    LabeledContent("序列号", value: serial)
                }
                LabeledContent("状态") {
                    Text(model.status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
                Button(role: .destructive) {
                    model.disconnect()
                } label: {
                    Label("断开连接", systemImage: "bolt.slash")
                }
                .disabled(model.busy)
            } else {
                LabeledContent("状态") {
                    Text(model.status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
                Button {
                    model.startScan()
                } label: {
                    Label {
                        HStack {
                            Text(model.scanning ? "扫描中…" : "扫描车辆")
                            Spacer()
                            Text("12 秒").font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        IconTile(symbol: "dot.radiowaves.left.and.right")
                    }
                }
                .disabled(model.busy || model.scanning)

                Button {
                    model.showScanner()
                } label: {
                    Label {
                        Text("设备列表")
                    } icon: {
                        IconTile(symbol: "list.bullet")
                    }
                }
                .disabled(model.busy)

                if model.lastDeviceID != nil {
                    Button {
                        model.reconnectLast()
                    } label: {
                        Label {
                            Text("直连上次设备")
                        } icon: {
                            IconTile(symbol: "arrow.triangle.2.circlepath")
                        }
                    }
                    .disabled(model.busy)
                }
            }
        } header: {
            stepHeader(1, "连接", done: model.connected, current: !model.connected)
        } footer: {
            if !model.connected {
                Text("让仪表保持通电，扫描会持续 12 秒。")
            }
        }
    }

    // MARK: - ② 认证

    private var authSection: some View {
        Section {
            if !model.connected {
                HStack(spacing: 10) {
                    Image(systemName: "lock.fill").foregroundStyle(.secondary)
                    Text("连接车辆后可认证").foregroundStyle(.secondary)
                }
            } else if model.authenticated {
                LabeledContent("状态") {
                    Text("已认证").foregroundStyle(.green)
                }
                Button {
                    model.loginWithSavedKey()
                } label: {
                    Label {
                        Text("重新认证")
                    } icon: {
                        IconTile(symbol: "arrow.clockwise")
                    }
                }
                .disabled(model.busy)
                if model.hasSavedKey {
                    Button(role: .destructive) {
                        model.forgetKey()
                    } label: {
                        Label("删除本机密钥", systemImage: "trash")
                    }
                    .disabled(model.busy)
                }
            } else {
                LabeledContent("车端密钥", value: model.identity?.savedKey == true ? "已保存" : "未保存")
                LabeledContent("本机密钥", value: model.hasSavedKey ? "Keychain" : "无")

                Button {
                    model.pair()
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("临时配对")
                            Text("60 秒内按下车辆按键").font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        IconTile(symbol: "key.horizontal")
                    }
                }
                .disabled(model.identity == nil || model.busy)

                Button {
                    model.loginWithSavedKey()
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("使用本机密钥登录")
                            Text("发送 0x5D 认证帧").font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        IconTile(symbol: "person.badge.key")
                    }
                }
                .disabled(!model.hasSavedKey || model.busy)

                Button {
                    Task {
                        do { _ = try await model.client.readIdentity() }
                        catch { model.alert = AlertState(title: "读取失败", message: error.localizedDescription) }
                    }
                } label: {
                    Label {
                        Text("重新读取身份")
                    } icon: {
                        IconTile(symbol: "person.text.rectangle")
                    }
                }
                .disabled(model.busy)

                if model.hasSavedKey {
                    Button(role: .destructive) {
                        model.forgetKey()
                    } label: {
                        Label("删除本机密钥", systemImage: "trash")
                    }
                }
            }
        } header: {
            stepHeader(2, "认证", done: model.authenticated, current: model.connected && !model.authenticated)
        } footer: {
            if model.connected && !model.authenticated {
                Text("身份读取成功后，车辆需要临时配对或本机密钥认证。")
            }
        }
    }

    private var firmwareRows: [FirmwareAsset] {
        FirmwareCatalog.assets(for: model.profile)
    }

    private func checkPresentation(_ asset: FirmwareAsset) -> (icon: String, label: String, color: Color) {
        switch model.checks[asset.fileName] {
        case nil: return ("clock", "待校验", .secondary)
        case "校验中…": return ("clock", "校验中…", .secondary)
        case "OK": return ("checkmark.circle.fill", "已校验", .green)
        default: return ("exclamationmark.circle.fill", "校验失败", .red)
        }
    }

    // MARK: - ③ 写入

    private var writeSection: some View {
        Section {
            Menu {
                ForEach(FirmwareProfile.allCases) { profile in
                    Button {
                        model.selectFirmwareProfile(profile)
                    } label: {
                        if profile == model.profile {
                            Label(profile.rawValue, systemImage: "checkmark")
                        } else {
                            Text(profile.rawValue)
                        }
                    }
                    .disabled(!model.canSelectFirmwareProfile(profile))
                }
            } label: {
                HStack {
                    Label {
                        Text("固件型号")
                    } icon: {
                        IconTile(symbol: "shippingbox")
                    }
                    Spacer()
                    Text(model.profile.rawValue).foregroundStyle(.secondary)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("固件型号")
            .accessibilityValue(model.profile.rawValue)
            .disabled(model.busy || model.extraBusy || model.throttleBusy)

            ForEach(firmwareRows, id: \.fileName) { asset in
                let check = checkPresentation(asset)
                let label = asset.fileName == FirmwareCatalog.mz3StockTft.fileName
                    ? FirmwareCatalog.tftLabel(for: model.profile) ?? asset.label
                    : asset.label
                HStack(spacing: 10) {
                    Image(systemName: check.icon)
                        .foregroundStyle(check.color)
                    Text(label).font(.subheadline)
                    Spacer()
                    Text(asset.bundledAsOriginal && check.label == "已校验" ? "哈希已校验" : check.label)
                        .font(.caption)
                        .foregroundStyle(check.color)
                }
            }
            Button {
                model.verifyProfile()
            } label: {
                Label {
                    Text("重新校验内置固件")
                } icon: {
                    IconTile(symbol: "checkmark.shield")
                }
            }
            .disabled(model.busy)

            if let note = model.profile.manualFirmwareWriteNote {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }

            if model.authenticated {
                if let stock = FirmwareCatalog.stock(for: model.profile), !stock.bundledAsOriginal {
                    Button {
                        model.requestWrite(.disStock)
                    } label: {
                        writeLabel("恢复原厂固件", stock.fileName, symbol: "arrow.down.doc")
                    }
                    .disabled(!canWriteBuiltIn)
                }

                if let speed = FirmwareCatalog.speed(for: model.profile) {
                    Button {
                        model.requestWrite(.disSpeed)
                    } label: {
                        writeLabel(model.profile.disWriteTitle,
                                   speed.thirdParty ? "第三方上传固件" : "只改显示限速",
                                   symbol: "speedometer")
                    }
                    .disabled(!canWriteBuiltIn)
                }

                if model.profile == .mzmix2024 {
                    Button {
                        model.requestWrite(.lightingFirmwareV14)
                    } label: {
                        writeLabel("写入灯效固件 v14", "DIS v601 · 新增灯效设置", symbol: "lightbulb.led")
                    }
                    .disabled(!canWriteBuiltIn)

                    Button {
                        model.requestWrite(.lightingFirmwareV13)
                    } label: {
                        writeLabel("写入灯效固件 v13", "DIS v601 · 单色功率触发颜色修复", symbol: "lightbulb.led")
                    }
                    .disabled(!canWriteBuiltIn)

                    Button {
                        model.requestWrite(.lightingFirmwareV12)
                    } label: {
                        writeLabel("写入灯效固件 v12", "DIS v601 · 旧版灯效", symbol: "lightbulb.led")
                    }
                    .disabled(!canWriteBuiltIn)

                    Button {
                        model.requestWrite(.lightingFirmware)
                    } label: {
                        writeLabel("写入灯效固件 v7", "DIS v601 专用，刷完才有灯光设置", symbol: "lightbulb.led")
                    }
                    .disabled(!canWriteBuiltIn)
                }

                if model.profile.hasRescue {
                    Button {
                        model.requestWrite(.disRescue)
                    } label: {
                        writeLabel("F2Z 救砖固件", "MZ2024 兼容层，仅限被引导层拒绝时", symbol: "bandage")
                    }
                    .disabled(!canWriteBuiltIn)
                }

                if model.profile.hasVoltageOptions {
                    Button {
                        model.requestWrite(.disVoltageStock)
                    } label: {
                        writeLabel("原厂 + 时间电压",
                                   FirmwareCatalog.voltage(for: model.profile, stock: true)?.fileName,
                                   symbol: "clock")
                    }
                    .disabled(!canWriteBuiltIn)

                    Button {
                        model.requestWrite(.disVoltageUnlock)
                    } label: {
                        writeLabel("显示解锁 + 时间电压",
                                   FirmwareCatalog.voltage(for: model.profile, stock: false)?.fileName,
                                   symbol: "clock.badge.checkmark")
                    }
                    .disabled(!canWriteBuiltIn)
                }

                if model.customDIS != nil {
                    Button(role: .destructive) {
                        model.requestWrite(.customDIS)
                    } label: {
                        Label("写入自定义 DIS", systemImage: "exclamationmark.triangle")
                    }
                    .disabled(!canWrite)
                }
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "lock.fill").foregroundStyle(.secondary)
                    Text("完成认证后解锁写入").foregroundStyle(.secondary)
                }
            }

            firmwareImportButton(for: .dis)

            NavigationLink {
                FirmwareHashView(model: model)
            } label: {
                Label {
                    Text("固件哈希")
                } icon: {
                    IconTile(symbol: "number")
                }
            }

            NavigationLink {
                FirmwareDiffView(model: model)
            } label: {
                Label {
                    Text("固件对比")
                } icon: {
                    IconTile(symbol: "arrow.left.arrow.right")
                }
            }
        } header: {
            stepHeader(3, "写入 · DIS 0x01", done: false, current: model.authenticated)
        } footer: {
            if model.authenticated {
                if !model.canWriteBuiltInFirmware {
                    Text(model.matchingFirmwareProfiles.isEmpty
                         ? "当前车辆没有已匹配的内置固件。仍可导入自定义文件。"
                         : "当前方案与已认证车辆不匹配。请选择匹配方案。")
                } else {
                    Text(model.selfTestOK == true
                         ? "写入前请确认两次，过程中保持 App 在前台。"
                         : "协议自检未通过，写入不可用（在「关于」里运行）。")
                }
            } else {
                Text("可以先选择固件型号或本地文件，认证后才能写入。")
            }
        }
    }

    private func writeLabel(_ title: String, _ subtitle: String?, symbol: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        } icon: {
            IconTile(symbol: symbol)
        }
    }

    private func firmwareImportButton(for target: FirmwareImportTarget) -> some View {
        let name = target.rawValue
        let firmware = target == .tft ? model.customTFT : model.customDIS
        return Button {
            firmwareImportError = nil
            firmwareImportTarget = target
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    if readingFirmware == target {
                        Text("正在读取 \(name) 文件…")
                    } else {
                        Text(firmware.map { "自定义 \(name)：\($0.name)" } ?? "选择自定义 \(name) 文件")
                        if let label = firmware?.knownLabel {
                            Text("已识别：\(label)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let error = firmwareImportError, error.target == target {
                        Text(error.message)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            } icon: {
                IconTile(symbol: "folder")
            }
        }
        .disabled(model.busy || readingFirmware != nil)
    }

    private var canWrite: Bool {
        canUseVehicleControls && readingFirmware == nil && model.selfTestOK == true
    }

    private var canWriteBuiltIn: Bool {
        canWrite && model.canWriteBuiltInFirmware
    }

    private var canUseVehicleControls: Bool {
        model.connected && model.authenticated && !model.busy && !model.extraBusy && !model.throttleBusy
    }

    // MARK: - TFT

    private var tftFirmwareSubtitle: String? {
        switch model.profile {
        case .fz3_110, .fz330, .mzmax2025: return FirmwareCatalog.tftLabel(for: model.profile)
        default: return FirmwareCatalog.tft(for: model.profile)?.fileName
        }
    }

    private var tftSection: some View {
        Section {
            Picker("TFT 写入通道", selection: $model.tftWriteTransport) {
                ForEach(TftWriteTransport.allCases, id: \.self) { transport in
                    Text(transport.rawValue).tag(transport)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.busy)

            if model.authenticated {
                Button {
                    model.checkTftWiFiConnection()
                } label: {
                    writeLabel("检查 TFT Wi-Fi 连接", "只检查 TCP 连通性", symbol: "wifi")
                }
                .disabled(!canUseVehicleControls)
            }

            if model.profile.hasTFT {
                Button {
                    model.requestWrite(.tftStock)
                } label: {
                    writeLabel(model.profile == .f2z110 ? "写入临时 TFT 固件" : "恢复 TFT 原厂",
                               tftFirmwareSubtitle,
                               symbol: "rectangle.on.rectangle")
                }
                .disabled(!canWriteBuiltIn)
            }

            if model.profile == .mmax2 {
                Button {
                    model.requestWrite(.mmax2TftReference)
                } label: {
                    writeLabel(FirmwareCatalog.mmax2TftReference.label, nil, symbol: "rectangle.on.rectangle")
                }
                .disabled(!canWrite || !model.canWriteMmax2TftReferences)

                Button {
                    model.requestWrite(.mmax2TftCardToggle)
                } label: {
                    writeLabel(FirmwareCatalog.mmax2TftCardToggle.label, nil, symbol: "pip")
                }
                .disabled(!canWrite || !model.canWriteMmax2TftReferences)
            }

            if model.profile == .mzmix2024 {
                Button {
                    model.requestWrite(.mzMixPowerPanel)
                } label: {
                    writeLabel("写入 TFT 功率面板 v17", "原厂 TFT v341 · 电压、电流和功率", symbol: "gauge.with.dots.needle.33percent")
                }
                .disabled(!canWriteBuiltIn)
            }

            firmwareImportButton(for: .tft)

            if model.authenticated, model.customTFT != nil {
                Button(role: .destructive) {
                    model.requestWrite(.customTFT)
                } label: {
                    Label("写入自定义 TFT", systemImage: "exclamationmark.octagon")
                }
                .disabled(!canWrite)
            }
        } header: {
            Text("TFT · 板 0x23")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if model.profile == .f2z110max {
                    Text("F2z 110 Max 的内置固件只有 DIS v2401。可选择自定义 TFT 文件。")
                } else if model.profile == .mmax2 {
                    Text("这两份包基于 M3 95C TFT，显示已在 QEMU 验证，MMAX2 110P 实车兼容性待验证。写入入口仅对已认证的 1RDA 车辆开放。")
                } else if !model.profile.hasTFT {
                    Text("\(model.profile.rawValue) 无内置 TFT 固件，可选择自定义 TFT 文件。")
                }
                Text("Wi-Fi 写入需先完成蓝牙认证。写入前请确认固件适用于这块屏。")
            }
        }
    }

    // MARK: - 灯条

    private var lightSection: some View {
        Section {
            ColorPicker("颜色", selection: $model.lastRGB, supportsOpacity: false)
            Button {
                model.setHandleLight(model.lastRGB)
            } label: {
                Label {
                    Text("发送到两侧灯条")
                } icon: {
                    IconTile(symbol: "lightbulb.fill")
                }
            }
            .disabled(!canUseVehicleControls)

            HStack(spacing: 18) {
                preset("白", .white)
                preset("红", .red)
                preset("绿", .green)
                preset("蓝", .blue)
                preset("关", .black)
                Spacer()
            }
            .padding(.vertical, 2)

            DisclosureGroup("高级") {
                Toggle("第 4 字节固定 255", isOn: $model.rgbForceWhiteChannel)
                Toggle("使用无应答写", isOn: Binding(
                    get: { !model.rgbUseResponseWrite },
                    set: { model.rgbUseResponseWrite = !$0 }
                ))
            }
        } header: {
            Text("灯条")
        } footer: {
            Text(model.authenticated
                 ? "命令即时生效；换颜色不变说明车机固件不接受自定义灯色。"
                 : "连接并认证后才能发送。")
        }
    }

    private func preset(_ name: String, _ color: Color) -> some View {
        Button {
            model.lastRGB = color
            model.setHandleLight(color)
        } label: {
            VStack(spacing: 4) {
                Circle()
                    .fill(color)
                    .frame(width: 26, height: 26)
                    .overlay(Circle().stroke(Color.secondary.opacity(0.3), lineWidth: 1))
                Text(name).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .disabled(!canUseVehicleControls)
    }

    private var throttleLightSection: some View {
        Section {
            Button {
                model.readThrottle()
            } label: {
                Label {
                    Text(model.throttleLoaded ? "重新读取设置" : "读取当前设置")
                } icon: {
                    IconTile(symbol: "arrow.down.circle")
                }
            }
            .disabled(!canUseVehicleControls)

            Toggle("启用油门爆闪", isOn: $model.throttle.enabled)
            HStack {
                Text("阈值")
                Slider(value: Binding(
                    get: { Double(model.throttle.thresholdPercent) },
                    set: { model.throttle.thresholdPercent = Int($0.rounded()) }
                ), in: 0...100, step: 1)
                Text("\(model.throttle.thresholdPercent)%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 38, alignment: .trailing)
            }
            ColorPicker("颜色", selection: Binding(
                get: { model.throttle.color },
                set: { model.setThrottleColor($0) }
            ), supportsOpacity: false)
            Picker("输入来源", selection: $model.throttle.source) {
                Text("A · mcu_handle").tag(0)
                Text("B · handle_ad").tag(1)
                Text("C · vcu_can").tag(2)
            }

            Button {
                model.readThrottleInputs()
            } label: {
                Label {
                    Text("读取油门输入")
                } icon: {
                    IconTile(symbol: "waveform.path.ecg")
                }
            }
            .disabled(!canUseVehicleControls)

            if model.authenticated, let inputs = model.throttleInputs {
                Text("A \(inputs.valid(for: 0) ? "\(inputs.mcuHandle)" : "—")   B \(inputs.valid(for: 1) ? "\(inputs.localHandleAD)" : "—")   C \(inputs.valid(for: 2) ? "\(inputs.vcuCanHandleAD)" : "—")   5V \(inputs.vcu5vAD)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 14) {
                Button("记录松开点") { model.calibrateThrottle(false) }
                    .disabled(model.throttleInputs == nil)
                Button("记录全油门") { model.calibrateThrottle(true) }
                    .disabled(model.throttleInputs == nil)
            }
            .buttonStyle(.borderless)
            .disabled(!canUseVehicleControls)

            Button {
                model.writeThrottle()
            } label: {
                Label {
                    Text("写入设置")
                } icon: {
                    IconTile(symbol: "arrow.up.circle")
                }
            }
            .disabled(!canUseVehicleControls || !model.throttle.calibrated)

            Button("恢复默认") { model.resetThrottle() }
                .disabled(!canUseVehicleControls)
        } header: {
            Text("灯光 · 油门爆闪")
        } footer: {
            Text(model.authenticated
                 ? "需要先刷 MZMIX2024 灯效固件。松开点与全油门点必须不同才能启用。写入后请断电重启仪表。"
                 : "连接并认证后才能读取或写入油门设置。")
        }
    }

    private var extraSection: some View {
        Section {
            DisclosureGroup("灯效（P 档 / 行车灯）") {
                zoneEditor(zone: 0, title: "P 档灯")
                zoneEditor(zone: 1, title: "行车灯")
                HStack(spacing: 18) {
                    Button("读取") { model.readLighting() }
                    Button("写入") { model.writeLighting() }
                        .disabled(!model.lightingLoaded)
                    Button("默认") { model.resetLighting() }
                    Spacer()
                }
                .buttonStyle(.borderless)
                .disabled(!canUseVehicleControls)
                Text("在「P 档灯」的模式中选择「呼吸」。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if model.canUseDisplayCap {
                DisclosureGroup("25 km/h 表显修复") {
                    HStack(spacing: 18) {
                        Button("读取") { model.readDisplayCap() }
                        if let enabled = model.displayCapEnabled {
                            Button(enabled ? "恢复原厂表显" : "开启表显修复") { model.toggleDisplayCap() }
                        }
                        Spacer()
                    }
                    .buttonStyle(.borderless)
                    .disabled(!canUseVehicleControls)
                    Text("需 DIS v601 灯效 v12、v13 或 v14。开启后显示实际车速，DIS 重启后恢复原厂表显。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            DisclosureGroup("功率诊断", isExpanded: $showPowerDiagnostic) {
                powerPollingButton(.diagnostic)
                Button("读取功率快照") { model.readPowerDiagnostic() }
                    .disabled(!canUseVehicleControls)
                if model.authenticated, let sample = model.powerSample {
                    Text("归一化 \(sample.hasNormalized ? "\(sample.normalized)" : "无效") · 原始 \(sample.hasRaw ? "\(sample.raw)" : "无效") · 除数 \(sample.hasDivisor ? "\(sample.divisor)" : "无效")")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: showPowerDiagnostic) { expanded in
                if !expanded, model.powerPolling == .diagnostic { model.stopPowerPolling() }
            }

            DisclosureGroup("功率峰值灯", isExpanded: $showPowerPeak) {
                powerPollingButton(.peak)
                powerPeakEditor
                HStack(spacing: 18) {
                    Button("读取") { model.readPowerPeak() }
                    Button("写入") { model.writePowerPeak() }
                        .disabled(model.powerPeak == nil)
                    Button("清峰值") { model.clearPowerPeak() }
                    Spacer()
                }
                .buttonStyle(.borderless)
                .disabled(!canUseVehicleControls)
                if model.authenticated, let peak = model.powerPeak {
                    Text("原始 \(peak.hasRaw ? "\(peak.raw)" : "—") · 峰值 \(peak.hasPeak ? "\(peak.peak)" : "—") · \(peak.hasPercent ? "\(peak.percent)%" : "—")")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: showPowerPeak) { expanded in
                if !expanded, model.powerPolling == .peak { model.stopPowerPolling() }
            }
        } header: {
            Text("灯效与诊断")
        } footer: {
            Text(model.authenticated
                 ? "这些命令需要 DIS v601 灯效固件，未刷时车端不会应答。"
                 : "连接并认证后才能读取诊断数据或操作灯效。")
        }
    }

    private func powerPollingButton(_ target: AppModel.PowerPolling) -> some View {
        let active = model.powerPolling == target
        return VStack(alignment: .leading, spacing: 4) {
            Button(active ? "停止实时读取" : "开始实时读取") { model.togglePowerPolling(target) }
                .disabled(!active && !canUseVehicleControls)
            if active {
                Text(model.powerPollingError ?? "实时读取中")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var powerPeakEditor: some View {
        let settings = model.powerPeakSettings
        let supportsModes = settings.protocolVersion == PowerPeak.version
        return Group {
            Toggle("启用", isOn: Binding(
                get: { settings.enabled },
                set: { model.setPowerPeakEnabled($0) }
            ))
            HStack {
                Text("阈值")
                Slider(value: Binding(
                    get: { Double(settings.thresholdPercent) },
                    set: { model.setPowerPeakThreshold(Int($0.rounded())) }
                ), in: 0...100, step: 1)
                Text("\(settings.thresholdPercent)%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 38, alignment: .trailing)
            }
            if supportsModes {
                advancedLightingMode("灯效", selection: Binding(
                    get: { settings.mode },
                    set: { model.setPowerPeakMode($0) }
                ))
            }
            if !supportsModes || settings.mode != LightingProtocol.rainbow {
                ColorPicker("颜色", selection: Binding(
                    get: { settings.color },
                    set: { model.setPowerPeakColor($0) }
                ), supportsOpacity: false)
            }
            if supportsModes && settings.mode == LightingProtocol.alternating {
                ColorPicker("第二组颜色", selection: Binding(
                    get: { settings.secondColor },
                    set: { model.setPowerPeakSecondColor($0) }
                ), supportsOpacity: false)
            }
            if supportsModes && settings.mode == LightingProtocol.strobe {
                frequencyStepper(settings.strobeHz, set: model.setPowerPeakFrequency)
            }
        }
        .disabled(!canUseVehicleControls || model.powerPeak == nil)
    }

    private func zoneEditor(zone: Int, title: String) -> some View {
        let state = model.lighting.state(zone)
        let supportsModes = model.lighting.protocolVersion == LightingProtocol.version
        let mode = Binding(
            get: { state.mode },
            set: { model.setLightingMode(zone: zone, mode: $0) }
        )
        return VStack(alignment: .leading, spacing: 6) {
            if supportsModes {
                advancedLightingMode(title, selection: mode)
            } else {
                Picker(title, selection: mode) {
                    Text("单色").tag(LightingProtocol.solid)
                    Text("爆闪").tag(LightingProtocol.strobe)
                    Text("呼吸").tag(LightingProtocol.breathing)
                }
                .pickerStyle(.segmented)
            }
            if !supportsModes || state.mode != LightingProtocol.rainbow {
                ColorPicker("颜色", selection: Binding(
                    get: { state.color },
                    set: { model.setLightingColor(zone: zone, color: $0) }
                ), supportsOpacity: false)
            }
            if supportsModes && state.mode == LightingProtocol.alternating {
                ColorPicker("第二组颜色", selection: Binding(
                    get: { state.secondColor },
                    set: { model.setLightingSecondColor(zone: zone, color: $0) }
                ), supportsOpacity: false)
            }
            if supportsModes && state.mode == LightingProtocol.strobe {
                frequencyStepper(state.strobeHz) { model.setLightingFrequency(zone: zone, frequency: $0) }
            }
        }
        .disabled(!canUseVehicleControls || !model.lightingLoaded)
        .padding(.vertical, 2)
    }

    private func advancedLightingMode(_ title: String, selection: Binding<Int>) -> some View {
        Picker(title, selection: selection) {
            Text("单色").tag(LightingProtocol.solid)
            Text("爆闪").tag(LightingProtocol.strobe)
            Text("呼吸").tag(LightingProtocol.breathing)
            Text("双色交替").tag(LightingProtocol.alternating)
            Text("彩虹").tag(LightingProtocol.rainbow)
        }
        .pickerStyle(.menu)
    }

    private func frequencyStepper(_ frequency: Int, set: @escaping (Int) -> Void) -> some View {
        Stepper("爆闪频率 \(frequency) Hz",
                value: Binding(get: { frequency }, set: set),
                in: LightingProtocol.minStrobeHz...LightingProtocol.maxStrobeHz)
    }

    private var mz3Section: some View {
        Section {
            Button { model.readMz3Speed() } label: {
                writeLabel("读取速度显示状态",
                           model.mz3SpeedDisplay.map { $0 == .actual ? "显示实际速度" : "使用原厂表显" },
                           symbol: "speedometer")
            }
            .disabled(model.busy || model.extraBusy)

            Button { model.toggleMz3Speed() } label: {
                writeLabel(model.mz3SpeedDisplay == .actual ? "恢复原厂表显" : "显示实际速度",
                           nil, symbol: "arrow.triangle.2.circlepath")
            }
            .disabled(model.busy || model.extraBusy || model.mz3SpeedDisplay == nil)

            Button { model.requestWrite(.mz3SpeedToggleFirmware) } label: {
                writeLabel("写入可控速度显示 DIS", FirmwareCatalog.mz3SpeedToggle.fileName,
                           symbol: "arrow.down.doc")
            }
            .disabled(!canWriteBuiltIn)

            Button { model.requestWrite(.mz3TftEgg) } label: {
                writeLabel("写入 TFT 彩蛋版 v607", FirmwareCatalog.mz3TftEgg.fileName, symbol: "sparkles")
            }
            .disabled(!canWriteBuiltIn)
        } header: {
            Text("MZ3 速度显示")
        } footer: {
            if !model.canUseMz3Display {
                Text("连接并认证匹配的 MZ3 30 后才能操作。")
            }
        }
    }

    // MARK: - 进度

    private var progressSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(Int(model.progress * 100))%")
                        .font(.title3.bold())
                        .monospacedDigit()
                    Spacer()
                    Text(model.progressDetail).font(.caption).foregroundStyle(.secondary)
                }
                ProgressView(value: model.progress)
                Text(model.stage).font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
        } header: {
            Text("写入进度")
        }
    }

    // MARK: - 日志

    private var logSection: some View {
        Section {
            NavigationLink {
                LogView(model: model)
            } label: {
                Label {
                    HStack {
                        Text("运行日志")
                        Spacer()
                        Text("\(model.logLines.count) 行").foregroundStyle(.secondary)
                    }
                } icon: {
                    IconTile(symbol: "text.alignleft")
                }
            }
            if let last = model.logLines.last {
                Text(last)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        } header: {
            Text("日志")
        }
    }

    // MARK: - 关于

    private var aboutSection: some View {
        Section {
            LabeledContent("版本", value: installedVersion?.label ?? "未知")
            Picker("外观", selection: Binding(
                get: { model.appearance },
                set: { model.appearance = $0; model.persistAppearance() }
            )) {
                ForEach(AppearanceMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            NavigationLink {
                SavedKeysView(model: model)
            } label: {
                Label {
                    HStack {
                        Text("已保存密钥")
                        Spacer()
                        Text("\(model.savedKeys.count)").foregroundStyle(.secondary)
                    }
                } icon: {
                    IconTile(symbol: "key.fill")
                }
            }

            Button {
                model.runSelfTest()
            } label: {
                Label {
                    Text("协议自检")
                } icon: {
                    IconTile(symbol: "checkmark.seal")
                }
            }

            if !model.selfTestLines.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(model.selfTestLines.indices, id: \.self) { index in
                        Text(model.selfTestLines[index])
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    if let ok = model.selfTestOK {
                        Text(ok ? "自检通过" : "自检失败")
                            .font(.caption.bold())
                            .foregroundStyle(ok ? .green : .red)
                    }
                }
                .padding(.vertical, 2)
            }

            NavigationLink {
                DisclaimerDocumentView(colorScheme: model.appearance.colorScheme)
            } label: {
                Label {
                    Text("免责声明")
                } icon: {
                    IconTile(symbol: "exclamationmark.shield")
                }
            }
        } header: {
            Text("关于")
        } footer: {
            Text("基于上游 Android 2.9.0 的 SwiftUI + CoreBluetooth 移植。固件写入有风险，请确认车型与固件包匹配。")
        }
    }

    // MARK: - 文件导入

    private func readFirmware(_ url: URL, target: FirmwareImportTarget) {
        guard readingFirmware == nil else { return }
        let hasAccess = url.startAccessingSecurityScopedResource()
        readingFirmware = target
        model.appendLog("[FW] 正在读取 \(target.rawValue) 文件 \(url.lastPathComponent)")
        Task { @MainActor in
            defer {
                if hasAccess { url.stopAccessingSecurityScopedResource() }
                readingFirmware = nil
            }
            do {
                let imported = try await Task.detached(priority: .userInitiated) {
                    try FirmwareCatalog.loadExternal(url: url, isTFT: target == .tft)
                }.value
                let firmware = CustomFirmware(name: url.lastPathComponent, data: imported.data,
                                              sha256: imported.sha256, knownLabel: imported.knownLabel)
                switch target {
                case .dis: model.customDIS = firmware
                case .tft: model.customTFT = firmware
                }
                model.appendLog("[FW] 加载\(target.rawValue) \(firmware.name) (\(firmware.size) 字节) SHA-256 \(firmware.sha256)")
            } catch {
                let message = "无法读取文件：\(error.localizedDescription)"
                firmwareImportError = (target, message)
                model.appendLog("[FW] \(target.rawValue) \(message)")
            }
        }
    }
}

struct IconTile: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 29, height: 29)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.accentColor)
            )
    }
}
