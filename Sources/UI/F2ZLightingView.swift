import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 仅在本机生成、导出或填入自定义 DIS，写入仍由首页单独发起。
struct F2ZLightingView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var config = F2ZLightingConfig()
    @State private var requestID: UUID?
    @State private var generated: (input: Input, firmware: CustomFirmware)?
    @State private var message: String?
    @State private var exporting = false

    private struct Input: Equatable {
        let config: F2ZLightingConfig
        let profile: FirmwareProfile
        let serial: String?
        let session: VehicleSession?
    }

    private var input: Input {
        Input(config: config, profile: model.profile, serial: model.identity?.serial, session: model.vehicleSession)
    }

    private var currentPackage: CustomFirmware? {
        guard let generated, generated.input == input, model.canPrepareF2ZLighting else { return nil }
        return generated.firmware
    }

    var body: some View {
        Form {
            Section {
                Label("F2z 110 Max · DIS 2401 半彩屏", systemImage: "lightbulb")
                    .font(.headline)
                Text("仅适用于 0KDK 半彩屏。F2z 110 v865、其他车型及屏幕版本均不适用。")
                    .font(.subheadline).foregroundStyle(.orange)
                if !model.canPrepareF2ZLighting {
                    Text("请确认已选 F2z 110 Max，当前车辆匹配且没有其他操作。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } footer: {
                Text("版本六底包由春知寒整理提供。可离线生成，填入 DIS 后仍需回到首页认证并确认写入。")
            }

            Section {
                F2ZLightEditor(mode: $config.parkingMode, shift: $config.parkingShift,
                               rgb: $config.parkingColor, parking: true)
            } header: {
                Text("低 P 档灯")
            } footer: {
                Text("低于约 3 km/h 时使用。主色选黑色可关闭低 P 档灯。")
            }

            Section {
                Toggle("启用行车灯", isOn: $config.runningEnabled)
                if config.runningEnabled {
                    F2ZLightEditor(mode: $config.runningMode, shift: $config.runningShift,
                                   rgb: $config.runningColor, parking: false)
                }
            } header: {
                Text("正常行车灯")
            } footer: {
                Text("常亮沿用原厂功率变色，呼吸使用所选主色。预览仅示意颜色和周期。")
            }

            Section {
                Toggle("保持 2401 底包速度显示", isOn: $config.displayEnabled)
            } header: {
                Text("速度显示")
            } footer: {
                Text(config.displayEnabled ? "当前未启用 25 km/h 显示限制，关闭开关可恢复限制。" : "当前已恢复 25 km/h 显示限制。")
            }

            packageSection
        }
        .navigationTitle("F2z 灯效固件包")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: input) { _ in
            if requestID != nil || generated != nil { message = "配置或车辆已变更，请重新生成。" }
            requestID = nil
            generated = nil
            exporting = false
        }
        .onChange(of: model.canPrepareF2ZLighting) { ready in
            if !ready {
                requestID = nil
                exporting = false
            }
        }
        .onDisappear { requestID = nil }
        .fileExporter(isPresented: $exporting,
                      document: currentPackage.map { LightingBin(data: $0.data) },
                      contentType: .data, defaultFilename: currentPackage?.name) { result in
            guard currentPackage != nil else { return }
            switch result {
            case .success(let url): message = "已保存 \(url.lastPathComponent)"
            case .failure(let error): message = "保存失败，\(error.localizedDescription)"
            }
        }
    }

    private var packageSection: some View {
        Section {
            Text(config.summary).font(.subheadline.weight(.medium))
            Button(action: generate) {
                if requestID != nil {
                    HStack {
                        ProgressView()
                        Text("正在校验底包并生成…")
                    }
                } else {
                    Label("生成灯效固件包", systemImage: "shippingbox")
                }
            }
            .disabled(!model.canPrepareF2ZLighting || requestID != nil)

            if let firmware = currentPackage {
                VStack(alignment: .leading, spacing: 6) {
                    Label("底包与生成结果校验通过", systemImage: "checkmark.circle.fill")
                        .font(.subheadline).foregroundStyle(.green)
                    Text(firmware.name).font(.footnote)
                    Text("\(firmware.size) 字节 · SHA-256").font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: firmware.sha256).font(.caption.monospaced())
                }
                .textSelection(.enabled)
                Button {
                    guard let package = currentPackage, package.sha256 == firmware.sha256 else { return }
                    if model.acceptF2ZLighting(package) {
                        dismiss()
                    } else {
                        message = "未填入 DIS，请重新核对车辆和固件。"
                    }
                } label: {
                    Label("填入自定义 DIS", systemImage: "tray.and.arrow.down")
                }
                Button {
                    guard currentPackage?.sha256 == firmware.sha256 else { return }
                    message = nil
                    exporting = true
                } label: {
                    Label("保存 .bin 文件", systemImage: "square.and.arrow.up")
                }
            }
            if let message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("本次配置")
        } footer: {
            Text("实车灯效及兼容性待验证。请先核对车型、屏幕和固件版本，准备好原厂恢复固件。刷错可能导致仪表无法启动。")
        }
    }

    private func generate() {
        guard model.canPrepareF2ZLighting, requestID == nil else { return }
        let id = UUID()
        let snapshot = input
        requestID = id
        message = nil
        generated = nil
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) { [settings = snapshot.config] in
                Result { try F2ZLightingGenerator.generate(settings) }
            }.value
            // 旧任务即使最后完成，也不能覆盖新任务或把包交给另一台车。
            guard requestID == id else { return }
            requestID = nil
            guard model.canPrepareF2ZLighting, input == snapshot else { return }
            switch result {
            case .success(let firmware): generated = (snapshot, firmware)
            case .failure(let error): message = "生成失败，\(error.localizedDescription)"
            }
        }
    }
}

private struct F2ZLightEditor: View {
    @Binding var mode: Int
    @Binding var shift: Int
    @Binding var rgb: Int
    let parking: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let periods: [Double] = [0.5, 1, 2, 4, 8]

    var body: some View {
        Picker("灯效模式", selection: $mode) {
            Text("常亮").tag(0)
            Text("呼吸").tag(2)
        }
        .pickerStyle(.segmented)
        ColorPicker(selection: color, supportsOpacity: false) {
            HStack {
                Text("主色")
                Text(verbatim: String(format: "#%06X", rgb))
                    .font(.subheadline.monospaced()).foregroundStyle(.secondary)
            }
        }
        if mode == 2 {
            Picker("呼吸周期", selection: $shift) {
                ForEach(Self.periods.indices, id: \.self) { index in
                    Text(String(format: "%g 秒", Self.periods[index])).tag(index + 1)
                }
            }
            .pickerStyle(.menu)
        }
        if parking || mode == 2 {
            preview
        } else {
            Label("随功率变色", systemImage: "bolt.fill")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var color: Binding<Color> {
        Binding(get: {
            Color(.sRGB, red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
        }, set: { newValue in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
            guard UIColor(newValue).getRed(&r, green: &g, blue: &b, alpha: nil) else { return }
            func byte(_ value: CGFloat) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
            rgb = (byte(r) << 16) | (byte(g) << 8) | byte(b)
        })
    }

    private var preview: some View {
        let breathing = mode == 2 && !reduceMotion && rgb != 0
        let period = Self.periods[shift - 1]
        return TimelineView(.animation(minimumInterval: 1 / 24, paused: !breathing)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period)
            let intensity = breathing ? 0.6 + 0.4 * cos(phase * 2 * .pi / period) : 1
            Capsule()
                .fill(color.wrappedValue)
                .frame(height: 6)
                .shadow(color: color.wrappedValue, radius: 6)
                .opacity(intensity)
                .padding(.horizontal, 16)
                .frame(height: 40)
                .background(Color(white: 0.09), in: RoundedRectangle(cornerRadius: 10))
        }
        .accessibilityHidden(true)
    }
}

private struct LightingBin: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
