import SwiftUI
import UIKit

enum MainTab: Hashable {
    case flash
    case tuning
    case settings
}

enum FirmwareImportTarget: String, Identifiable {
    case dis = "DIS"
    case tft = "TFT"

    var id: String { rawValue }
}

struct RootView: View {
    @ObservedObject var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("dismissedReleaseUpdate") private var dismissedRelease = ""

    @State private var selectedTab: MainTab = .flash
    @State private var availableUpdate: ReleaseUpdate?
    @State private var nextUpdateCheck: Date = .distantPast
    @State private var firmwareImportTarget: FirmwareImportTarget?
    @State private var readingFirmware: FirmwareImportTarget?
    @State private var firmwareImportError: (target: FirmwareImportTarget, message: String)?

    @State private var showLightBar = false
    @State private var showThrottle = false
    @State private var showPowerDiagnostic = false
    @State private var showPowerPeak = false

    private let installedVersion = AppVersion(
        version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
        build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    )

    private var activeUpdateBanner: (update: ReleaseUpdate, version: AppVersion, url: URL)? {
        guard !model.busy,
              let update = availableUpdate,
              update.tagName != dismissedRelease,
              let version = AppVersion(tag: update.tagName),
              let url = update.releaseURL else { return nil }
        return (update, version, url)
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            FlashTabView(
                model: model,
                readingFirmware: readingFirmware,
                firmwareImportError: firmwareImportError,
                onPickFirmware: { target in
                    firmwareImportError = nil
                    firmwareImportTarget = target
                }
            )
            .tabItem {
                Label("刷机", systemImage: "arrow.down.circle.fill")
            }
            .tag(MainTab.flash)

            TuningTabView(
                model: model,
                readingFirmware: readingFirmware,
                showLightBar: $showLightBar,
                showThrottle: $showThrottle,
                showPowerDiagnostic: $showPowerDiagnostic,
                showPowerPeak: $showPowerPeak,
                onGoToConnect: { selectedTab = .flash }
            )
            .tabItem {
                Label("调校", systemImage: "slider.horizontal.3")
            }
            .tag(MainTab.tuning)

            SettingsTabView(
                model: model,
                installedVersion: installedVersion,
                activeUpdate: activeUpdateBanner,
                onDismissUpdate: { tag in dismissedRelease = tag }
            )
            .tabItem {
                Label("设置", systemImage: "gearshape.fill")
            }
            .tag(MainTab.settings)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            activeTransferBanner
        }
        .tint(.accentColor)
        .preferredColorScheme(model.appearance.colorScheme)
        .alert(item: $model.alert) { state in
            if let action = state.action {
                return Alert(
                    title: Text(state.title),
                    message: Text(state.message),
                    primaryButton: .default(Text(action.label), action: action.run),
                    secondaryButton: .cancel(Text("取消"))
                )
            }
            return Alert(
                title: Text(state.title),
                message: Text(state.message),
                dismissButton: .default(Text("好"))
            )
        }
        .alert(item: $model.confirm) { state in
            Alert(
                title: Text(state.title),
                message: Text(state.message),
                primaryButton: state.destructive
                    ? .destructive(Text(state.confirmLabel)) { state.onConfirm() }
                    : .default(Text(state.confirmLabel)) { state.onConfirm() },
                secondaryButton: .cancel(Text("取消"), action: state.onCancel)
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
        .sheet(item: $model.tftHotspotRecovery, onDismiss: model.tftHotspotSheetDismissed) { recovery in
            TftManualHotspotView(
                hotspot: recovery.hotspot,
                failureMessage: recovery.failureMessage,
                localNetworkDenied: recovery.localNetworkDenied,
                onContinue: recovery.onContinue,
                onUseBluetooth: recovery.onUseBluetooth
            )
        }
        .fullScreenCover(isPresented: $model.showDisclaimer) {
            DisclaimerView(
                onAccept: { model.acceptDisclaimer() },
                onCancel: { model.showDisclaimer = false },
                colorScheme: model.appearance.colorScheme
            )
        }
        .onAppear { model.verifyProfile() }
        .onChange(of: model.profile) { _ in
            collapseControls()
            model.verifyProfile()
        }
        .onChange(of: model.vehicleSession) { _ in collapseControls() }
        .onChange(of: model.writingFirmware) { writing in
            if writing { selectedTab = .flash }
        }
        .onChange(of: model.preparingTFT) { preparing in
            if preparing { selectedTab = .flash }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                ScreenAwake.reapplyIfNeeded()
            } else if phase == .background {
                model.cancelHotspotPreparation()
                model.stopPowerPolling()
                model.saveLogsBeforeSuspension()
            }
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

    @ViewBuilder
    private var activeTransferBanner: some View {
        if model.preparingTFT {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    ProgressView().scaleEffect(0.8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.stage.isEmpty ? "正在连接仪表 Wi-Fi…" : model.stage)
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                        Text("页面可自由滑动查看日志，不会卡死")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("取消") { model.cancelHotspotPreparation() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial)
            .overlay(Divider(), alignment: .bottom)
        } else if model.writingFirmware {
            let t = model.otaTelemetry
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    ProgressView().scaleEffect(0.8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t.isVerifyingOnDash
                             ? "传输已完成 · 车机校验 MD5/CRC 中，请勿断电"
                             : "固件写入中 · \(t.transportLabel.isEmpty ? "请保持前台" : t.transportLabel)")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(t.isVerifyingOnDash ? .orange : .primary)
                            .lineLimit(1)
                        if t.hasData {
                            Text("\(t.formattedSentAndTotal) · \(t.packetIndex)/\(t.packetCount)包 · \(t.formattedSpeed) · 剩\(t.etaText)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else {
                            Text(model.stage)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    Text("\(Int(model.progress * 100))%")
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundStyle(t.isVerifyingOnDash ? Color.orange : Color.accentColor)
                    if model.canStopTFT {
                        Button("停止", role: .destructive) { model.confirmStopTFT() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .fixedSize()
                    }
                }
                ProgressView(value: min(1, max(0, model.progress)))
                    .tint(t.isVerifyingOnDash ? .orange : .accentColor)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(.ultraThinMaterial)
            .overlay(Divider(), alignment: .bottom)
        }
    }

    private func collapseControls() {
        showLightBar = false
        showThrottle = false
        showPowerPeak = false
        showPowerDiagnostic = false
    }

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
                let firmware = try await Task.detached(priority: .userInitiated) {
                    try FirmwareCatalog.loadExternal(url: url, isTFT: target == .tft)
                }.value
                switch target {
                case .dis: model.customDIS = firmware
                case .tft: model.customTFT = firmware
                }
                model.appendLog("[FW] 加载\(target.rawValue) \(firmware.name) (\(firmware.size) 字节) SHA-256 \(firmware.sha256) · \(firmware.containerStatus)")
            } catch {
                // A failed replacement must not leave the previous file available for writing.
                switch target {
                case .dis: model.customDIS = nil
                case .tft: model.customTFT = nil
                }
                let message = "无法导入文件：\(error.localizedDescription)"
                firmwareImportError = (target, message)
                model.appendLog("[FW] \(target.rawValue) \(message)")
            }
        }
    }
}

// MARK: - 通用视觉组件（克制苹果工具风）

struct IconTile: View {
    let symbol: String
    var tint: Color = .accentColor
    var prominent: Bool = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(prominent ? Color.white : tint)
            .frame(width: 28, height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(prominent ? tint : tint.opacity(0.12))
            )
    }
}

struct StatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous).fill(color.opacity(0.14))
        )
    }
}

/// 单条固件右侧的紧凑校验徽章（直接读取 `model.checks[asset.fileName]`）
struct FirmwareCheckBadge: View {
    let status: String?

    private var presentation: (icon: String, label: String, color: Color) {
        switch status {
        case "OK":
            return ("checkmark.circle.fill", "已校验", .green)
        case "校验中…":
            return ("clock", "校验中", .secondary)
        case nil:
            return ("clock", "待校验", .secondary)
        default:
            return ("exclamationmark.circle.fill", "异常", .red)
        }
    }

    var body: some View {
        let info = presentation
        HStack(spacing: 3) {
            Image(systemName: info.icon)
                .font(.system(size: 10, weight: .semibold))
            Text(info.label)
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(info.color)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous).fill(info.color.opacity(0.13))
        )
        .fixedSize()
    }
}

/// 车辆身份与车型匹配安全核对卡（用于「车辆调校」顶层防误刷/误操作）
struct VehicleSafetyBannerCard: View {
    @ObservedObject var model: AppModel
    let onGoToConnect: () -> Void

    private var hasProfileMismatch: Bool {
        model.firmwareProfileWarning != nil
    }

    private var badgeText: String {
        if !model.connected { return "未连接" }
        if !model.authenticated { return "待认证" }
        if hasProfileMismatch { return "车型冲突" }
        return "已认证"
    }

    private var badgeColor: Color {
        if !model.connected { return .secondary }
        if !model.authenticated || hasProfileMismatch { return .orange }
        return .green
    }

    private var shieldSymbol: String {
        if !model.connected { return "bolt.horizontal.circle" }
        if !model.authenticated { return "lock.shield" }
        if hasProfileMismatch { return "exclamationmark.shield.fill" }
        return "checkmark.shield.fill"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(badgeColor.opacity(0.13))
                        .frame(width: 40, height: 40)
                    Image(systemName: shieldSymbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(badgeColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(model.connected ? model.deviceTitle : "未连接车辆")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if let serial = model.identity?.serial {
                        Text(VehicleModelCatalog.visibleDeviceName(serial))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    } else {
                        Text(model.connected ? "请先在「刷机」页完成认证" : "连接并认证后解锁安全调校")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 4)
                StatusPill(text: badgeText, color: badgeColor)
            }

            Divider()

            HStack(spacing: 8) {
                Text("目标车型")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(model.profile.rawValue)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.secondary.opacity(0.12))
                    )
                Spacer(minLength: 4)
                if !model.authenticated {
                    Button("去认证") { onGoToConnect() }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                } else if !hasProfileMismatch {
                    Label("车型核对通过", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                }
            }

            if let warning = model.firmwareProfileWarning {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.top, 1)
                    Text(warning)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.orange.opacity(0.12))
                )
            }
        }
        .padding(.vertical, 4)
    }
}
