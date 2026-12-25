import SwiftUI

@main
struct NinebotDebugApp: App {
    @StateObject private var model: AppModel

    init() {
        let model = AppModel(logStore: .applicationStore(), resumeStore: FirmwareResumeStore(defaults: .standard))
        _model = StateObject(wrappedValue: model)
    }

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
        }
    }
}
