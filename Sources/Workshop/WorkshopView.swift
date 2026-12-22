import SwiftUI
import PhotosUI
import ImageIO
import UniformTypeIdentifiers

/// 只有会改变固件的设置才参与结果失效判断。
struct WorkshopSettings: Equatable {
    var theme: WorkshopTheme = .asuka
    var wallpaper: UIImage?
    var wallScale: CGFloat = 1
    var offX: CGFloat = 0
    var offY: CGFloat = 0
    var crosshair = false
    var tint = false
    var menu = true
    var custom = false
    var nos: WorkshopNos = .nos50
    var meter: WorkshopMeterMode = .drain
    var opacity = 100
    var voltCorr: Double = -0.2

    var options: WorkshopOptions {
        var opt = WorkshopOptions()
        opt.theme = theme
        opt.wallpaper = wallpaper?.cgImage
        opt.wallScale = wallScale
        opt.offX = offX
        opt.offY = offY
        opt.crosshair = crosshair
        opt.tint = tint
        opt.menu = menu
        opt.custom = custom
        opt.nos = nos
        opt.meter = meter
        opt.opacity = opacity
        opt.voltCorr = voltCorr
        return opt.normalized
    }

    mutating func setWallpaper(_ image: UIImage?) {
        wallpaper = image
        wallScale = 1
        offX = 0
        offY = 0
        if image == nil {
            crosshair = false
            tint = false
        }
    }
}

/// 在本机生成 MZMIX2024 的 TFT 主题固件，移植自 ninebot-web 工坊。
struct WorkshopView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var settings = WorkshopSettings()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var brightness: Double = 100
    @State private var simSpeed: Double = 36
    @State private var hazardTicks = 0
    @State private var requestID: UUID?
    @State private var generated: (settings: WorkshopSettings, result: WorkshopResult)?
    @State private var message: String?
    @State private var showPicker = false
    @State private var photoRequestID: UUID?
    @State private var photoError: String?
    @State private var original: (id: OriginalID, image: CGImage)?
    @State private var exporting = false
    @State private var sharing = false
    @State private var shareURL: URL?

    private var options: WorkshopOptions { settings.options }
    private struct OriginalID: Equatable {
        let theme: WorkshopTheme
        let template: Bool
        // 蓄能布局为仪表预留更多空间，原壁纸可能需要重新压缩。
        let meter: WorkshopMeterMode
    }
    private var originalID: OriginalID? {
        guard settings.wallpaper == nil else { return nil }
        return OriginalID(theme: options.theme, template: options.isTemplate, meter: options.meter)
    }
    private var originalImage: CGImage? {
        guard let original, original.id == originalID else { return nil }
        return original.image
    }
    private var loadingPhoto: Bool { photoRequestID != nil }
    private var displaySpeed: Int { hazardTicks > 0 ? 0 : min(25, Int(simSpeed)) }
    private var hazardLit: Bool { hazardTicks > 0 && (reduceMotion || hazardTicks.isMultiple(of: 2)) }

    private var currentResult: WorkshopResult? {
        guard !loadingPhoto, let generated, generated.settings == settings else { return nil }
        return generated.result
    }

    var body: some View {
        Form {
            previewSection
            modeSection
            wallpaperSection
            adjustmentSection
            demoSection
            resultSection
        }
        .disabled(requestID != nil || loadingPhoto)
        .navigationTitle("主题工坊")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: originalID) {
            guard let id = originalID else {
                original = nil
                return
            }
            guard original?.id != id else { return }
            let input = options
            let image = await Task.detached(priority: .utility) {
                try? WorkshopEngine.defaultWallpaper(for: input)
            }.value
            guard !Task.isCancelled, id == originalID, let image else { return }
            original = (id, image)
        }
        .onChange(of: settings) { _ in
            message = generated != nil ? "配置已变更，请重新生成。" : nil
            generated = nil
        }
        .task(id: hazardTicks > 0) {
            // 每半秒切换一次，离开页面后由 SwiftUI 取消任务。
            while hazardTicks > 0 {
                do { try await Task.sleep(nanoseconds: 500_000_000) }
                catch { return }
                guard !Task.isCancelled else { return }
                hazardTicks -= 1
            }
        }
        .onDisappear {
            hazardTicks = 0
            requestID = nil
            photoRequestID = nil
        }
        .sheet(isPresented: $showPicker) {
            WorkshopImagePicker { provider in
                showPicker = false
                if let provider { loadPhoto(provider) }
            }
        }
        .fileExporter(isPresented: $exporting,
                      document: currentResult.map { WorkshopBin(data: $0.data) },
                      contentType: .data, defaultFilename: currentResult?.name) { outcome in
            switch outcome {
            case .success(let url): message = "已保存 \(url.lastPathComponent)"
            case .failure(let error): message = "保存失败，\(error.localizedDescription)"
            }
        }
        .sheet(isPresented: $sharing, onDismiss: clearShare) { [shareURL] in
            if let shareURL { ActivityShareView(items: [shareURL]) }
        }
    }

    private var previewSection: some View {
        Section {
            WorkshopPreview(options: options, originalImage: originalImage, offX: $settings.offX, offY: $settings.offY,
                            brightness: brightness, speed: displaySpeed, hazardLit: hazardLit)
                .frame(maxWidth: 280)
                .frame(maxWidth: .infinity)
                .allowsHitTesting(requestID == nil && !loadingPhoto)
        } header: {
            Text("仪表预览 · MZMIX2024（0WDA）TFT v341")
        } footer: {
            if settings.wallpaper != nil {
                Text("拖动壁纸可调整构图。仪表数据为模拟值，实车显示可能与预览不同。")
            } else if originalImage != nil {
                Text("当前使用主题原图。仪表数据为模拟值，实车显示可能与预览不同。")
            } else {
                Text("仪表数据为模拟值。渐变色示意壁纸区域，生成时使用主题原图。")
            }
        }
    }

    // 选项显示引擎实际使用的值，切换到固定模式时保留用户之前的选择。
    private func selection<Value>(_ key: KeyPath<WorkshopOptions, Value>, storing choice: Binding<Value>) -> Binding<Value> {
        Binding(get: { options[keyPath: key] }, set: { choice.wrappedValue = $0 })
    }

    private var modeSection: some View {
        Section {
            Picker("主题", selection: $settings.theme) {
                ForEach(WorkshopTheme.allCases, id: \.self) { t in Text(t.title).tag(t) }
            }
            Toggle("二级菜单", isOn: selection(\.menu, storing: $settings.menu))
                .disabled(!options.menuSwitchable)
            Toggle("自定义主题（Menu8）", isOn: selection(\.custom, storing: $settings.custom))
                .disabled(!options.customSwitchable)
            Picker("NOS 模式", selection: selection(\.nos, storing: $settings.nos)) {
                ForEach(options.availableNos, id: \.self) { n in Text(n.title).tag(n) }
            }
            .disabled(options.availableNos.count < 2)
            Picker("仪表模式", selection: selection(\.meter, storing: $settings.meter)) {
                ForEach(options.availableMeters, id: \.self) { m in Text(m.title).tag(m) }
            }
            .disabled(options.availableMeters.count < 2)
        } header: {
            Text("主题与模式")
        } footer: {
            Text(modeNote)
        }
        .pickerStyle(.menu)
    }

    private var modeNote: String {
        if options.isTemplate {
            let title = options.isCustomMode ? "Menu8 模板" : "当前模板"
            return "\(title)固定含二级菜单，使用蓄能喷射和 50% 开度联动。"
        }
        if options.supportsOpacity {
            return "透明和普通初号机固定含二级菜单，使用蓄能喷射和功率触发。"
        }
        return "当前主题无二级菜单。蓄能喷射可选择功率触发或 50% 开度联动。"
    }

    private var wallpaperSection: some View {
        Section {
            if settings.wallpaper != nil {
                WorkshopWallpaper(options: options, offX: $settings.offX, offY: $settings.offY)
                    .frame(maxHeight: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .frame(maxWidth: .infinity)
                    .allowsHitTesting(requestID == nil && !loadingPhoto)
                    .accessibilityLabel("壁纸裁切预览")
            }
            if loadingPhoto {
                ProgressView("正在读取图片…")
            } else {
                Button { showPicker = true } label: {
                    Label(settings.wallpaper == nil ? "选择壁纸图片" : "更换壁纸图片", systemImage: "photo")
                }
            }
            if let photoError { Text(photoError).font(.footnote).foregroundStyle(.orange) }
            if settings.wallpaper != nil {
                VStack(spacing: 10) {
                    adjustment("画面缩放", $settings.wallScale, in: 0.5...3, step: 0.01,
                               display: String(format: "%.2f×", settings.wallScale))
                    adjustment("水平偏移", $settings.offX, in: -120...120, display: "\(Int(settings.offX))")
                    adjustment("垂直偏移", $settings.offY, in: -120...120, display: "\(Int(settings.offY))")
                }
                Toggle("叠加 EVA-02 战术准星与角标", isOn: $settings.crosshair)
                Toggle("驾驶舱暗红色调", isOn: $settings.tint)
                Button("清除壁纸", role: .destructive) {
                    photoError = nil
                    settings.setWallpaper(nil)
                }
            }
        } header: {
            Text("壁纸（可选） · \(options.wallSize.w) × \(options.wallSize.h)")
        } footer: {
            Text("未选图时使用主题原图。旧版主题空间不足时会自动压缩原图，为仪表布局留出空间。压缩可能降低色阶，仍超出容量时会停止生成。")
        }
    }

    private func adjustment<Value: BinaryFloatingPoint>(_ title: String, _ value: Binding<Value>,
                                                        in range: ClosedRange<Value>, step: Value.Stride = 1,
                                                        display: String) -> some View where Value.Stride: BinaryFloatingPoint {
        VStack(spacing: 4) {
            LabeledRow(title, value: display)
                .font(.subheadline)
                .monospacedDigit()
                .accessibilityHidden(true)
            Slider(value: value, in: range, step: step)
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text(display))
        }
    }

    private var adjustmentSection: some View {
        Section {
            adjustment(options.theme == .glass ? "数据文字明暗" : "底板明暗",
                       Binding(get: { Double(options.opacity) }, set: { settings.opacity = Int($0.rounded()) }), in: 0...100,
                       display: options.supportsOpacity ? "\(options.opacity)%" : "不适用")
                .disabled(!options.supportsOpacity)
            adjustment("预览亮度", $brightness, in: 40...140, display: "\(Int(brightness))%")
            adjustment("电压修正", selection(\.voltCorr, storing: $settings.voltCorr), in: -1...1, step: 0.01,
                       display: options.supportsVoltage ? String(format: "%+.2f V", options.voltCorr) : "不适用")
                .disabled(!options.supportsVoltage)
        } header: {
            Text("其他")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("原「底板透明度」选项调节颜色亮度。0–100% 对应原亮度的 55–100%，透明主题调整数据文字，普通初号机调整底板。")
                Text("非模板主题仅在蓄能喷射模式下写入电压修正值。预览亮度不会写入固件。")
            }
        }
    }

    private var demoSection: some View {
        Section {
            VStack(spacing: 12) {
                HStack {
                    Image(systemName: "arrow.left").foregroundStyle(hazardLit ? Color.green : Color.secondary)
                    Spacer()
                    Text("表显 \(displaySpeed) km/h").font(.headline.monospacedDigit())
                    Spacer()
                    Image(systemName: "arrow.right").foregroundStyle(hazardLit ? Color.green : Color.secondary)
                }
                .accessibilityElement(children: .combine)
                adjustment("模拟车速", $simSpeed, in: 0...99, display: "\(Int(simSpeed)) km/h")
                    .disabled(hazardTicks > 0)
            }
            Button(hazardTicks > 0 ? "模拟停车中，双闪剩余 \((hazardTicks + 1) / 2) 秒" : "模拟急刹双闪（5 秒）") {
                hazardTicks = 10
            }
            .disabled(hazardTicks > 0)
        } header: {
            Text("演示")
        } footer: {
            Text("车速和双闪仅用于离线预览。表显最高 25 km/h，急刹后停车双闪 5 秒。开启「减弱动态效果」时，双闪箭头保持常亮。")
        }
    }

    private var resultSection: some View {
        Section {
            if requestID != nil {
                ProgressView("正在生成并校验…")
            } else {
                Button(action: generate) {
                    Label("生成 TFT 固件", systemImage: "wand.and.stars")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
            }
            if let result = currentResult {
                VStack(alignment: .leading, spacing: 6) {
                    Text(result.name).font(.footnote.monospaced())
                    Text(result.info).font(.caption).foregroundStyle(.secondary)
                }
                .textSelection(.enabled)
                Button { exporting = true } label: { Label("保存 .bin 文件", systemImage: "folder") }
                Button(action: share) { Label("分享 .bin 文件", systemImage: "square.and.arrow.up") }
                Button("填入自定义 TFT") {
                    guard let currentResult, model.acceptWorkshopTFT(currentResult) else {
                        message = "未填入，请核对车型、方案和连接状态。"
                        return
                    }
                    dismiss()
                }
                .disabled(!model.canAcceptWorkshopTFT)
                Button("写入此 TFT（\(model.tftWriteTransport.rawValue)）", role: .destructive) {
                    guard let currentResult, model.requestWorkshopWrite(currentResult) else {
                        message = "未发起写入，请检查车辆认证、所选方案和协议自检结果。"
                        return
                    }
                    dismiss()
                }
                .disabled(!model.canAcceptWorkshopTFT || model.selfTestOK != true)
                .accessibilityHint("进入首页的两次写入确认")
            }
            if let message { Text(message).font(.footnote) }
        } header: {
            Text("本机生成")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("可离线生成、保存和分享。选择 MZMIX2024 方案并完成车辆认证后，可填入自定义 TFT，填入不会写入车辆。")
                Text("写入需通过协议自检和两次确认，车辆电量须高于 \(FirmwareWriteBattery.cutoff)%。")
                Text("仅适用于 MZMIX2024（0WDA）TFT v341，尚未实车验证。写错可能导致仪表无法启动。")
            }
        }
    }

    private func generate() {
        guard requestID == nil, !loadingPhoto else { return }
        guard settings.wallpaper == nil || settings.wallpaper?.cgImage != nil else {
            message = "无法读取当前壁纸，请重新选图或清除壁纸。"
            return
        }
        let id = UUID()
        let snapshot = settings
        let options = snapshot.options
        requestID = id
        generated = nil
        message = nil
        Task { @MainActor in
            let outcome = await Task.detached(priority: .userInitiated) {
                Result { try WorkshopEngine.bundled().generate(options, sources: WorkshopSources.bundled()) }
            }.value
            guard requestID == id else { return }
            requestID = nil
            guard settings == snapshot else { return }
            switch outcome {
            case .success(let result):
                generated = (snapshot, result)
                model.appendLog("[WS] \(result.info)")
            case .failure(let error):
                message = "生成失败，\(error.localizedDescription)"
                model.appendLog("[WS] 生成失败，\(error.localizedDescription)")
            }
        }
    }

    private func loadPhoto(_ provider: NSItemProvider) {
        let id = UUID()
        photoRequestID = id
        photoError = nil
        provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, _ in
            // 系统提供的临时文件只在回调期间有效。缩小大图并先应用 EXIF 方向，预览和生成共用同一张图。
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 3072
            ]
            let image = url.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }
                .flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }
            DispatchQueue.main.async {
                guard photoRequestID == id else { return }
                photoRequestID = nil
                guard let image else {
                    photoError = "未能读取图片，已保留原设置。请重新选择。"
                    return
                }
                settings.setWallpaper(UIImage(cgImage: image))
            }
        }
    }

    private func share() {
        guard let currentResult else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let url = folder.appendingPathComponent(currentResult.name)
            try currentResult.data.write(to: url, options: .atomic)
            shareURL = url
            sharing = true
        } catch {
            try? FileManager.default.removeItem(at: folder)
            message = "分享失败，\(error.localizedDescription)"
        }
    }

    private func clearShare() {
        if let shareURL { try? FileManager.default.removeItem(at: shareURL.deletingLastPathComponent()) }
        shareURL = nil
    }
}

private struct WorkshopBin: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct WorkshopImagePicker: UIViewControllerRepresentable {
    let onPick: (NSItemProvider?) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let vc = PHPickerViewController(configuration: config)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: WorkshopImagePicker
        init(_ parent: WorkshopImagePicker) { self.parent = parent }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            parent.onPick(results.first?.itemProvider)
        }
    }
}
