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
    @State private var selectedTab: MainTab = .flash
    #if NTM_LOCAL
    static let appTitle = "No.9 本地 · NTM"
    #elseif THEME_STORE
    static let appTitle = "No.9 调试 · 商店"
    #else
    static let appTitle = "No.9调试"
    #endif

    #if !NTM_LOCAL
    @AppStorage("dismissedReleaseUpdate") private var dismissedRelease = ""
    @State private var availableUpdate: ReleaseUpdate?
    @State private var nextUpdateCheck: Date = .distantPast
    #endif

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

    private var activeUpdateBanner: ReleaseUpdateBanner? {
        #if NTM_LOCAL
        return nil
        #else
        guard model.isOperationIdle,
              let update = availableUpdate,
              update.tagName != dismissedRelease,
              let version = AppVersion(tag: update.tagName),
              let url = update.releaseURL else { return nil }
        return ReleaseUpdateBanner(version: version, installedVersion: installedVersion, url: url) {
            dismissedRelease = update.tagName
        }
        #endif
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            FlashTabView(
                model: model,
                readingFirmware: readingFirmware,
                firmwareImportError: firmwareImportError,
                activeUpdate: activeUpdateBanner,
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
                activeUpdate: activeUpdateBanner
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
        // Keep the legacy alert presenters on separate view branches on iOS 15.
        .background {
            Color.clear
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
        .onChange(of: selectedTab) { tab in
            // TabView retains inactive tabs, so collapsing disclosure groups alone won't stop reads.
            if tab != .tuning { model.stopPowerPolling() }
        }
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
        #if !NTM_LOCAL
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
        #endif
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
                        Text("请保持应用在前台，可在「设置」中查看日志。")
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
                             ? "仪表校验中，请勿断电"
                             : "\(t.transportLabel.isEmpty ? "固件" : t.transportLabel) 写入中，请保持前台")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(t.isVerifyingOnDash ? .orange : .primary)
                            .fixedSize(horizontal: false, vertical: true)
                        if t.hasData {
                            Text(t.isVerifyingOnDash
                                 ? t.formattedSentAndTotal
                                 : "\(t.packetIndex)/\(t.packetCount) 包 · \(t.formattedSpeed) · 剩余 \(t.etaText)")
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
                        Button("停止写入", role: .destructive) { model.confirmStopTFT() }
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

// MARK: - 通用视觉组件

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

extension AppModel {
    var selectedProfileNotice: String? {
        guard connected else { return nil }
        guard let serial = identity?.serial else {
            return authenticated ? "尚未读取车辆身份，请核对车型。" : nil
        }
        if let warning = firmwareProfileWarning { return warning }
        if profile == .mmax2, !VehicleModelCatalog.normalize(serial).hasPrefix("1RDA") {
            return "当前序列号不适用 MMAX2 110P 的内置 TFT 固件，这些固件仅限 1RDA。"
        }
        return nil
    }
}
