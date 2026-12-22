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

    var options: WorkshopOptions {
        var opt = WorkshopOptions()
        opt.theme = theme
        opt.wallpaper = wallpaper?.cgImage
        opt.wallScale = wallScale
        opt.offX = offX
        opt.offY = offY
        opt.crosshair = crosshair
        opt.tint = tint
        return opt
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
    @State private var loadingPhoto = false
    @State private var exporting = false
    @State private var sharing = false
    @State private var shareURL: URL?

    private var currentResult: WorkshopResult? {
        guard let generated, generated.settings == settings else { return nil }
        return generated.result
    }

    var body: some View {
        Form {
            previewSection
            modeSection
            wallpaperSection
            resultSection
        }
        .disabled(requestID != nil || loadingPhoto)
        .navigationTitle("主题工坊")
        .navigationBarTitleDisplayMode(.inline)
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
            WorkshopPreview(theme: settings.theme, wallpaper: settings.wallpaper,
                            wallScale: settings.wallScale, offX: $settings.offX, offY: $settings.offY,
                            crosshair: settings.crosshair, tint: settings.tint,
                            brightness: brightness, speed: hazardTicks > 0 ? 0 : min(25, Int(simSpeed)),
                            hazardLit: hazardTicks > 0 && (reduceMotion || hazardTicks.isMultiple(of: 2)))
                .frame(maxWidth: 280)
                .frame(maxWidth: .infinity)
                .allowsHitTesting(requestID == nil && !loadingPhoto)
            VStack(alignment: .leading) {
                Text("预览亮度 \(Int(brightness))%").font(.caption)
                Slider(value: $brightness, in: 40...140, step: 1)
                    .accessibilityLabel("预览亮度")
                    .accessibilityValue("\(Int(brightness))%")
            }
            VStack(alignment: .leading) {
                Text("模拟车速 \(Int(simSpeed)) km/h").font(.caption)
                Slider(value: $simSpeed, in: 0...99, step: 1)
                    .accessibilityLabel("模拟车速")
                    .accessibilityValue("\(Int(simSpeed)) km/h")
                    .disabled(hazardTicks > 0)
            }
            Button(hazardTicks > 0 ? "模拟停车中，双闪剩余 \((hazardTicks + 1) / 2) 秒" : "模拟急刹双闪（5 秒）") {
                hazardTicks = 10
            }
            .disabled(hazardTicks > 0)
        } header: {
            Text("仪表预览 · MZMIX2024（0WDA）TFT v341")
        } footer: {
            Text("亮度、模拟车速和双闪仅用于预览，不写入固件。表显最高 25 km/h。开启「减弱动态效果」时，双闪箭头保持常亮。")
        }
    }

    private var modeSection: some View {
        Section {
            Picker("主题", selection: $settings.theme) {
                ForEach(WorkshopTheme.allCases, id: \.self) { t in Text(t.title).tag(t) }
            }
        } header: {
            Text("Menu8 模板")
        } footer: {
            Text("四款模板均保留二级菜单和 NOS 50% 开度联动。")
        }
    }

    private var wallpaperSection: some View {
        Section {
            if loadingPhoto {
                ProgressView("正在读取图片…")
            } else {
                Button(settings.wallpaper == nil ? "选择壁纸图片" : "更换壁纸图片") { showPicker = true }
            }
            if settings.wallpaper != nil {
                VStack(alignment: .leading) {
                    Text("画面缩放 \(String(format: "%.2f", settings.wallScale))×").font(.caption)
                    Slider(value: $settings.wallScale, in: 0.5...3, step: 0.01)
                        .accessibilityLabel("画面缩放")
                    Text("水平偏移 \(Int(settings.offX))").font(.caption)
                    Slider(value: $settings.offX, in: -120...120, step: 1)
                        .accessibilityLabel("水平偏移")
                    Text("垂直偏移 \(Int(settings.offY))").font(.caption)
                    Slider(value: $settings.offY, in: -120...120, step: 1)
                        .accessibilityLabel("垂直偏移")
                }
                Toggle("叠加战术准星与角标", isOn: $settings.crosshair)
                Toggle("暗红色遮罩", isOn: $settings.tint)
                Button("清除壁纸", role: .destructive) {
                    settings.wallpaper = nil
                    settings.crosshair = false
                    settings.tint = false
                }
            }
        } header: {
            Text("壁纸（必选）")
        } footer: {
            Text("选图后可拖动预览中的壁纸调整构图。压缩时可能降低色阶，实车显示可能与预览不同。")
        }
    }

    private var resultSection: some View {
        Section {
            if requestID != nil {
                ProgressView("正在生成并校验…")
            } else {
                Button(action: generate) { Label("生成 TFT 固件", systemImage: "wand.and.stars") }
                    .disabled(settings.wallpaper?.cgImage == nil)
            }
            if let result = currentResult {
                Text(result.info).font(.footnote).textSelection(.enabled)
                Button("保存 .bin 文件") { exporting = true }
                Button("分享 .bin 文件", action: share)
                Button("填入自定义 TFT") {
                    guard let currentResult, model.acceptWorkshopTFT(currentResult) else {
                        message = "未填入，请核对车型、方案和连接状态。"
                        return
                    }
                    dismiss()
                }
                .disabled(!model.canAcceptWorkshopTFT)
            }
            if let message { Text(message).font(.footnote) }
        } header: {
            Text("本机生成")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("可离线生成、保存和分享。选择 MZMIX2024 方案并完成车辆认证后，可填入自定义 TFT，不会自动写入。")
                Text("仅适用于 MZMIX2024（0WDA）TFT v341，尚未实车验证。写错可能导致仪表无法启动。")
            }
        }
    }

    private func generate() {
        guard requestID == nil, !loadingPhoto, settings.wallpaper?.cgImage != nil else { return }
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
        loadingPhoto = true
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
                loadingPhoto = false
                guard let image else {
                    message = "未能读取壁纸，请重新选择图片。"
                    return
                }
                settings.wallpaper = UIImage(cgImage: image)
                settings.wallScale = 1
                settings.offX = 0
                settings.offY = 0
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
