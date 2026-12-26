import SwiftUI
import WebKit

struct NTMPreviewControls: Equatable {
    var gear = "D"
    var speed = 42.0
    var battery = 76.0
    var playing = true
    var charge = false
    var boot = 0

    var maximumSpeed: Double {
        if charge || gear == "P" || gear == "H" { return 0 }
        return gear == "R" ? 8 : 120
    }

    var currentSpeed: Double { min(maximumSpeed, speed) }

    var arguments: [String: Any] {
        ["gear": charge ? "P" : gear, "speed": currentSpeed, "battery": battery,
         "playing": playing, "boot": boot, "charge": charge]
    }
}

@MainActor
final class NTMPreviewRenderer: NSObject, ObservableObject, WKNavigationDelegate {
    enum Status: Equatable {
        case loading, ready(boot: Bool, charge: Bool), failed(String)
    }

    @Published private(set) var status: Status = .loading
    let webView: WKWebView
    private var payload: Data?
    private var controls = NTMPreviewControls()
    private var inFlight = false
    private var timeout: Task<Void, Never>?

    // No file URLs, page scripts, remote resources or native message handlers.
    private static let html = """
    <!DOCTYPE html><html lang="zh-CN"><head>
    <meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <style>
    html,body,canvas{margin:0;width:100%;height:100%;background:black;overflow:hidden}
    body{display:grid;place-items:center;color:white;font:14px -apple-system,sans-serif}
    canvas{display:block;object-fit:contain}
    </style></head><body><canvas id="screen" width="854" height="480"></canvas></body></html>
    """

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        for name in ["vm", "id6charge", "preview"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "js", subdirectory: "ThemePreview"),
                  let script = try? String(contentsOf: url, encoding: .utf8) else { break }
            config.userContentController.addUserScript(WKUserScript(
                source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient
            ))
        }
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.isUserInteractionEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.isScrollEnabled = false
    }

    func start(_ data: Data, controls: NTMPreviewControls) {
        guard (129...1_048_576).contains(data.count) else {
            status = .failed("主题大小无效，请选择 1 MiB 以内的 .ntm 文件。")
            return
        }
        guard webView.configuration.userContentController.userScripts.count == 3 else {
            status = .failed("内置预览资源不完整，请重新安装应用。")
            return
        }
        self.controls = controls
        payload = data
        status = .loading
        webView.loadHTMLString(Self.html, baseURL: nil)
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard !Task.isCancelled, self?.status == .loading else { return }
            self?.fail("加载超时，请重试或选择其他主题。")
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let local = action.request.url?.absoluteString == "about:blank" && action.targetFrame?.isMainFrame == true
        decisionHandler(local ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let data = payload else { return }
        payload = nil
        let initial = controls
        let script = """
        try { return window.preview.start(blob, state, sha256); }
        catch (e) { return {error: e.message}; }
        """
        webView.callAsyncJavaScript(script, arguments: ["blob": data.base64EncodedString(), "state": initial.arguments,
                                                        "sha256": data.count == 734_208 ? sha256Hex(data) : ""],
                                    in: nil, in: .defaultClient) { [weak self] result in
            guard let self, self.status == .loading else { return }
            self.timeout?.cancel()
            guard case .success(let value) = result, let info = value as? [String: Any],
                  let boot = info["boot"] as? Bool, let charge = info["charge"] as? Bool else {
                let error = try? result.get() as? [String: Any]
                let reason = error?["error"] as? String
                if reason == "渲染超时" {
                    self.fail("预览渲染超时，请稍后重新加载。")
                } else if reason == "主题校验失败，请重新选择文件" {
                    self.fail("主题校验失败，请重新选择文件。")
                } else {
                    self.fail("未能加载主题。请重试或检查 .ntm 文件是否完整。")
                }
                return
            }
            self.status = .ready(boot: boot, charge: charge)
            if initial != self.controls { self.apply(self.controls) }
        }
    }

    func apply(_ state: NTMPreviewControls) {
        controls = state
        guard case .ready = status, !inFlight else { return }
        inFlight = true
        webView.callAsyncJavaScript("return window.preview.update(state)", arguments: ["state": state.arguments],
                                    in: nil, in: .defaultClient) { [weak self] result in
            guard let self else { return }
            self.inFlight = false
            if case .failure = result {
                self.fail("无法渲染当前画面，请重试。")
            } else if state != self.controls {
                self.apply(self.controls)
            }
        }
    }

    private func fail(_ reason: String) {
        timeout?.cancel()
        payload = nil
        status = .failed(reason)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fail("无法载入预览，请重试。")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fail("无法启动预览，请重试。")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        fail("预览已中断，请重新加载。")
    }
}
