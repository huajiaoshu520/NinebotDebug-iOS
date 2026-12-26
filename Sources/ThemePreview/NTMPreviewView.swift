import SwiftUI
import WebKit

struct NTMPreviewView: View {
    let data: Data
    let name: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var renderer = NTMPreviewRenderer()
    @State private var controls = NTMPreviewControls()

    private var activeControls: NTMPreviewControls {
        var state = controls
        state.playing = state.playing && phase == .active
        return state
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(verbatim: name).font(.headline).lineLimit(2)
                    ZStack {
                        Color.black
                        PreviewCanvas(webView: renderer.webView)
                        if renderer.status == .loading {
                            ProgressView("正在解析主题…").tint(.white).foregroundColor(.white)
                        }
                    }
                    .aspectRatio(854.0 / 480, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("模拟仪表")
                    .accessibilityValue("\(Int(controls.currentSpeed)) 公里每小时，电量 \(Int(controls.battery))%")

                    switch renderer.status {
                    case .loading: EmptyView()
                    case .ready(let boot, let charge):
                        panel(boot: boot, charge: charge)
                    case .failed(let reason):
                        Label(reason, systemImage: "exclamationmark.triangle").font(.callout)
                        Button("重新加载") { renderer.start(data, controls: activeControls) }
                            .buttonStyle(.bordered)
                    }

                    Text("预览只用模拟数据。不同主题会把同一挡位显示成不同字母，实车以仪表为准。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding()
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("主题预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
        .onAppear { renderer.start(data, controls: activeControls) }
        .onChange(of: activeControls) { renderer.apply($0) }
    }

    @ViewBuilder
    private func panel(boot: Bool, charge: Bool) -> some View {
        HStack(spacing: 12) {
            Button { controls.playing.toggle() } label: {
                Label(controls.playing ? "暂停" : "播放", systemImage: controls.playing ? "pause.fill" : "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            if boot {
                Button {
                    controls.charge = false
                    controls.boot += 1
                    controls.playing = true
                } label: {
                    Label("开机动画", systemImage: "power").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .controlSize(.large)

        VStack(spacing: 12) {
            if charge {
                Toggle("充电画面", isOn: $controls.charge)
                Divider()
            }
            if !controls.charge {
                HStack {
                    Label("模拟挡位", systemImage: "gearshape.2")
                    Spacer()
                    Picker("挡位", selection: $controls.gear) {
                        ForEach(["P", "R", "H", "A", "E", "C", "F", "D", "S", "X1", "X2"], id: \.self) {
                            Text(verbatim: $0).tag($0)
                        }
                    }
                    .pickerStyle(.menu).labelsHidden()
                }
                Divider()
                HStack {
                    Label("速度", systemImage: "speedometer")
                    Spacer()
                    Text("\(Int(controls.currentSpeed)) km/h").monospacedDigit()
                }
                Slider(value: Binding(get: { controls.currentSpeed }, set: { controls.speed = $0 }),
                       in: 0...max(1, controls.maximumSpeed), step: 1)
                    .disabled(controls.maximumSpeed == 0)
                    .accessibilityLabel("模拟速度")
                Divider()
            }
            HStack {
                Label("电量", systemImage: "battery.75")
                Spacer()
                Text("\(Int(controls.battery))%").monospacedDigit()
            }
            Slider(value: $controls.battery, in: 0...100, step: 1)
                .accessibilityLabel("模拟电量")
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct PreviewCanvas: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
