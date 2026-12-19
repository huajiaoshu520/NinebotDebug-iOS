import CoreLocation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct TftManualHotspotView: View {
    let hotspot: TftWiFiInfo
    let failureMessage: String
    let localNetworkDenied: Bool
    let onContinue: () -> Void
    let onUseBluetooth: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var location = TftHotspotLocationAuthorization()
    @State private var verification: Task<Void, Never>?
    @State private var verificationError: TftWiFiNetwork.JoinError?
    @State private var copiedPassword = false

    var body: some View {
        CompatNavigationStack {
            Form {
                if !failureMessage.isEmpty {
                    Section {
                        Text(failureMessage).foregroundStyle(.secondary)
                        if localNetworkDenied {
                            Button("打开 App 权限设置", action: openAppSettings)
                        }
                    }
                }
                Section {
                    LabeledRow("热点名称") {
                        Text(verbatim: hotspot.ssid).textSelection(.enabled)
                    }
                    if !hotspot.passphrase.isEmpty {
                        Button(copiedPassword ? "再次复制热点密码" : "复制热点密码", action: copyPassword)
                        if copiedPassword {
                            Text("密码已复制到本机剪贴板，2 分钟后过期。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("打开系统「设置」里的「无线局域网」，连接上面显示的仪表热点后返回。")
                }
                Section {
                    Button(verification == nil ? "已连接，检查热点" : "正在检查热点") { verify() }
                        .disabled(verification != nil)
                    if let verificationError {
                        Text(verificationError.localizedDescription)
                            .font(.footnote).foregroundStyle(.secondary)
                        if verificationError == .ssidUnavailable {
                            locationActions
                        }
                    }
                }
                if let onUseBluetooth {
                    Section {
                        Button("改用蓝牙", action: onUseBluetooth)
                            .disabled(verification != nil)
                    }
                }
            }
            .navigationTitle("手动连接仪表热点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { location.refresh() }
            if phase == .background {
                verification?.cancel()
                verificationError = nil
            }
        }
        .onDisappear { verification?.cancel() }
    }

    @ViewBuilder
    private var locationActions: some View {
        switch location.access {
        case .notDetermined, .reduced:
            Button("允许精确位置以检查热点", action: location.request)
            Text("此权限用于让 iOS 提供当前 Wi-Fi 名称。App 不读取位置坐标。")
                .font(.footnote).foregroundStyle(.secondary)
        case .denied:
            Button("打开 App 权限设置", action: openAppSettings)
        case .precise:
            EmptyView()
        }
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private func verify() {
        guard verification == nil else { return }
        verificationError = nil
        verification = Task { @MainActor in
            defer { verification = nil }
            do {
                try await TftWiFiNetwork.verifyCurrentHotspot(hotspot)
                try Task.checkCancellation()
                onContinue()
            } catch is CancellationError {
                return
            } catch let error as TftWiFiNetwork.JoinError {
                verificationError = error
            } catch {
                verificationError = .associationUnconfirmed
            }
        }
    }

    private func copyPassword() {
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: hotspot.passphrase]],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)]
        )
        copiedPassword = true
    }
}

@MainActor
private final class TftHotspotLocationAuthorization: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum Access {
        case notDetermined, reduced, precise, denied
    }

    @Published private(set) var access: Access = .notDetermined
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        refresh()
    }

    func refresh() {
        switch manager.authorizationStatus {
        case .notDetermined: access = .notDetermined
        case .authorizedAlways, .authorizedWhenInUse:
            access = manager.accuracyAuthorization == .fullAccuracy ? .precise : .reduced
        default: access = .denied
        }
    }

    func request() {
        switch access {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .reduced: manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "TftHotspotSSID")
        case .precise, .denied: break
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in self?.refresh() }
    }
}
