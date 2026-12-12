import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct RootView: View {
    @ObservedObject var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("dismissedReleaseUpdate") private var dismissedRelease = ""
    @State private var availableUpdate: ReleaseUpdate?
    @State private var nextUpdateCheck: Date = .distantPast

    private let installedVersion = AppVersion(
        version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
        build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    )
    @State private var importingDIS = false
    @State private var importingTFT = false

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
                if model.profile.hasTFT {
                    tftSection
                } else if model.profile == .f2z110max {
                    tftUnavailableSection
                }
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
                Alert(title: Text(state.title), message: Text(state.message), dismissButton: .default(Text("好")))
            }
            .fileImporter(isPresented: $importingDIS, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
                handleImport(result, isTFT: false)
            }
            .fileImporter(isPresented: $importingTFT, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
                handleImport(result, isTFT: true)
            }
            .onAppear { model.verifyProfile() }
            .onChange(of: model.profile) { _ in model.verifyProfile() }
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
                .disabled(model.scanning)

                Button {
                    model.showScanner()
                } label: {
                    Label {
                        Text("设备列表")
                    } icon: {
                        IconTile(symbol: "list.bullet")
                    }
                }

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
                if model.hasSavedKey {
                    Button(role: .destructive) {
                        model.forgetKey()
                    } label: {
                        Label("删除本机密钥", systemImage: "trash")
                    }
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
        [
            FirmwareCatalog.stock(for: model.profile),
            FirmwareCatalog.speed(for: model.profile),
            FirmwareCatalog.voltage(for: model.profile, stock: true),
            FirmwareCatalog.voltage(for: model.profile, stock: false),
            FirmwareCatalog.rescue(for: model.profile),
            FirmwareCatalog.tft(for: model.profile),
            model.profile == .mz3_30 ? FirmwareCatalog.mz3SpeedToggle : nil,
            model.profile == .mz3_30 ? FirmwareCatalog.mz3TftEgg : nil,
        ].compactMap { $0 }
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
            Picker(selection: Binding(
                get: { model.profile },
                set: { model.profile = $0; model.persistProfile() }
            )) {
                ForEach(FirmwareProfile.allCases) { profile in
                    Text(profile.rawValue).tag(profile)
                }
            } label: {
                Label {
                    Text("固件型号")
                } icon: {
                    IconTile(symbol: "shippingbox")
                }
            }

            ForEach(firmwareRows, id: \.fileName) { asset in
                let check = checkPresentation(asset)
                HStack(spacing: 10) {
                    Image(systemName: check.icon)
                        .foregroundStyle(check.color)
                    Text(asset.label).font(.subheadline)
                    Spacer()
                    Text(check.label)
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

            if model.authenticated {
                Button {
                    model.requestWrite(.disStock)
                } label: {
                    writeLabel("恢复原厂固件", FirmwareCatalog.stock(for: model.profile).fileName, symbol: "arrow.down.doc")
                }
                .disabled(!canWrite)

                Button {
                    model.requestWrite(.disSpeed)
                } label: {
                    writeLabel("写入显示解锁",
                               model.profile.isThirdPartySpeed ? "第三方上传固件" : "只改显示限速",
                               symbol: "speedometer")
                }
                .disabled(!canWrite)

                if model.profile == .mzmix2024 {
                    Button {
                        model.requestWrite(.lightingFirmware)
                    } label: {
                        writeLabel("写入灯效固件 v7", "DIS v601 专用，刷完才有灯光设置", symbol: "lightbulb.led")
                    }
                    .disabled(!canWrite)
                }

                if model.profile.hasRescue {
                    Button {
                        model.requestWrite(.disRescue)
                    } label: {
                        writeLabel("F2Z 救砖固件", "MZ2024 兼容层，仅限被引导层拒绝时", symbol: "bandage")
                    }
                    .disabled(!canWrite)
                }

                if model.profile.hasVoltageOptions {
                    Button {
                        model.requestWrite(.disVoltageStock)
                    } label: {
                        writeLabel("原厂 + 时间电压",
                                   FirmwareCatalog.voltage(for: model.profile, stock: true)?.fileName,
                                   symbol: "clock")
                    }
                    .disabled(!canWrite)

                    Button {
                        model.requestWrite(.disVoltageUnlock)
                    } label: {
                        writeLabel("显示解锁 + 时间电压",
                                   FirmwareCatalog.voltage(for: model.profile, stock: false)?.fileName,
                                   symbol: "clock.badge.checkmark")
                    }
                    .disabled(!canWrite)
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

            Button {
                importingDIS = true
            } label: {
                Label {
                    Text(model.customDIS.map { "自定义 DIS：\($0.name)" } ?? "选择自定义 DIS 文件")
                } icon: {
                    IconTile(symbol: "folder")
                }
            }
            .disabled(model.busy)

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
                Text(model.selfTestOK == true
                     ? "内置固件已按上游 SHA-256 校验；写入前两次确认，过程中保持 App 在前台。"
                     : "协议自检未通过，写入不可用（在「关于」里运行）。")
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

    private var canWrite: Bool {
        model.authenticated && !model.busy && model.selfTestOK == true
    }

    private var canUseVehicleControls: Bool {
        model.connected && model.authenticated && !model.busy && !model.extraBusy && !model.throttleBusy
    }

    // MARK: - TFT

    private var tftSection: some View {
        Section {
            Button {
                model.requestWrite(.tftStock)
            } label: {
                writeLabel(model.profile == .f2z110 ? "写入临时 TFT 固件" : "恢复 TFT 原厂",
                           model.profile == .fz330 ? FirmwareCatalog.tftLabel(for: model.profile)
                               : FirmwareCatalog.tft(for: model.profile)?.fileName,
                           symbol: "rectangle.on.rectangle")
            }
            .disabled(!canWrite)

            Button {
                importingTFT = true
            } label: {
                Label {
                    Text(model.customTFT.map { "自定义 TFT：\($0.name)" } ?? "选择自定义 TFT 文件")
                } icon: {
                    IconTile(symbol: "folder")
                }
            }

            .disabled(model.busy)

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
            Text("TFT 写错可能导致仪表无法启动。")
        }
    }

    private var tftUnavailableSection: some View {
        Section {
            Text("F2z 110 Max 没有 TFT 资产，只提供 DIS 2401 原厂与显示解锁。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } header: {
            Text("TFT")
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
                 ? "需要先刷「灯效固件 v7」。松开点与全油门点必须不同才能启用；写入后请断电重启仪表。"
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
                    Button("默认") { model.resetLighting() }
                    Spacer()
                }
                .buttonStyle(.borderless)
                .disabled(!canUseVehicleControls)
            }

            DisclosureGroup("P 档呼吸灯") {
                ColorPicker("颜色", selection: Binding(
                    get: { Color(red: Double(model.pBreathe.r)/255, green: Double(model.pBreathe.g)/255, blue: Double(model.pBreathe.b)/255) },
                    set: { model.setPBreatheColor($0) }
                ), supportsOpacity: false)
                HStack(spacing: 18) {
                    Button("读取") { model.readPBreathe() }
                    Button("写入") { model.writePBreathe() }
                    Button("默认") { model.resetPBreathe() }
                    Spacer()
                }
                .buttonStyle(.borderless)
                .disabled(!canUseVehicleControls)
            }

            DisclosureGroup("功率诊断") {
                Button("读取功率快照") { model.readPowerDiagnostic() }
                    .disabled(!canUseVehicleControls)
                if model.authenticated, let sample = model.powerSample {
                    Text("归一化 \(sample.hasNormalized ? "\(sample.normalized)" : "无效") · 原始 \(sample.hasRaw ? "\(sample.raw)" : "无效") · 除数 \(sample.hasDivisor ? "\(sample.divisor)" : "无效")")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }

            DisclosureGroup("功率峰值灯") {
                Toggle("启用", isOn: Binding(
                    get: { model.powerPeakSettings.enabled },
                    set: { model.setPowerPeakEnabled($0) }
                ))
                HStack {
                    Text("阈值")
                    Slider(value: Binding(
                        get: { Double(model.powerPeakSettings.thresholdPercent) },
                        set: { model.setPowerPeakThreshold(Int($0.rounded())) }
                    ), in: 0...100, step: 1)
                    Text("\(model.powerPeakSettings.thresholdPercent)%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)
                }
                ColorPicker("颜色", selection: Binding(
                    get: { model.powerPeakSettings.color },
                    set: { model.setPowerPeakColor($0) }
                ), supportsOpacity: false)
                HStack(spacing: 18) {
                    Button("读取") { model.readPowerPeak() }
                    Button("写入") { model.writePowerPeak() }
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
        } header: {
            Text("灯效与诊断")
        } footer: {
            Text(model.authenticated
                 ? "这些命令需要 DIS v601 灯效固件，未刷时车端不会应答。"
                 : "连接并认证后才能读取诊断数据或操作灯效。")
        }
    }

    private func zoneEditor(zone: Int, title: String) -> some View {
        let state = model.lighting.state(zone)
        return VStack(alignment: .leading, spacing: 6) {
            Picker(title, selection: Binding(
                get: { state.mode },
                set: { model.setLightingMode(zone: zone, mode: $0) }
            )) {
                Text("单色").tag(0)
                Text("爆闪").tag(1)
                Text("呼吸").tag(2)
            }
            .pickerStyle(.segmented)
            ColorPicker("颜色", selection: Binding(
                get: { state.color },
                set: { model.setLightingColor(zone: zone, color: $0) }
            ), supportsOpacity: false)
        }
        .padding(.vertical, 2)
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
            .disabled(!canWrite)

            Button { model.requestWrite(.mz3TftEgg) } label: {
                writeLabel("写入 TFT 彩蛋版 v607", FirmwareCatalog.mz3TftEgg.fileName, symbol: "sparkles")
            }
            .disabled(!canWrite)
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
            LabeledContent("版本", value: "2.8.2")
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
            Text("基于上游 Android 2.8.2 的 SwiftUI + CoreBluetooth 移植。固件写入有风险，请确认车型与固件包匹配。")
        }
    }

    // MARK: - 文件导入

    private func handleImport(_ result: Result<[URL], Error>, isTFT: Bool) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let data = try FirmwareCatalog.loadExternal(url: url)
                if isTFT {
                    model.customTFT = CustomFirmware(name: url.lastPathComponent, data: data)
                } else {
                    model.customDIS = CustomFirmware(name: url.lastPathComponent, data: data)
                }
                model.appendLog("[FW] 加载\(isTFT ? "TFT" : "DIS") \(url.lastPathComponent) (\(data.count) 字节)")
            } catch {
                model.alert = AlertState(title: "无法读取文件", message: error.localizedDescription)
            }
        case .failure(let error):
            model.alert = AlertState(title: "选择文件失败", message: error.localizedDescription)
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
