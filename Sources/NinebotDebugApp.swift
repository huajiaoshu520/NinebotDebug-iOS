import SwiftUI

@main
struct NinebotDebugApp: App {
    @StateObject private var model: AppModel
    @State private var showSplash = !UIAccessibility.isReduceMotionEnabled

    init() {
        #if THEME_STORE
        TransferLive.closeInterrupted()
        #endif
        let model = AppModel(logStore: .applicationStore(), resumeStore: FirmwareResumeStore(defaults: .standard))
        _model = StateObject(wrappedValue: model)
    }

    var body: some Scene {
        WindowGroup {
            // 先显示开屏，再挂载首页，避免首次启动的免责声明盖住开屏。
            if showSplash {
                GlitchSplashView {
                    withAnimation(.easeOut(duration: 0.24)) { showSplash = false }
                }
                .transition(.opacity)
            } else {
                RootView(model: model)
            }
        }
    }
}
