import UIKit
import UniformTypeIdentifiers

/// 用 UIKit 直接弹出系统文件选择器。
///
/// 原来两个 SwiftUI `.fileImporter` 修饰符挂在同一个 `Form` 上；在 iPhone 17 Pro（iOS 26.4.2）上
/// 点「选择自定义 DIS 文件」不会出现选择器。这里改为从最上层的视图控制器直接 present
/// `UIDocumentPickerViewController`，不经过 SwiftUI 的呈现逻辑。
@MainActor
enum DocumentPicker {
    /// 选择器的 delegate 是弱引用，所以协调器要自己留着。
    private static var coordinator: Coordinator?

    /// 在最上层视图控制器上弹出文件选择器，选中一个文件后在主线程回调。
    static func present(onPick: @escaping @MainActor (URL) -> Void, attempt: Int = 0) {
        guard coordinator == nil, let presenter = topViewController() else { return }
        // 上一个页面正在弹出或收起时 present 会被 UIKit 忽略：等它结束再来一次，最多等 3 秒
        if presenter.isBeingPresented || presenter.isBeingDismissed {
            guard attempt < 5 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                present(onPick: onPick, attempt: attempt + 1)
            }
            return
        }
        let coordinator = Coordinator(onPick: onPick)
        self.coordinator = coordinator
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = coordinator
        presenter.present(picker, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
        let window = windows.first { $0.isKeyWindow } ?? windows.first { !$0.isHidden }
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }

    @MainActor
    private final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: @MainActor (URL) -> Void

        init(onPick: @escaping @MainActor (URL) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first {
                onPick(url)
            }
            DocumentPicker.coordinator = nil
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            DocumentPicker.coordinator = nil
        }
    }
}
