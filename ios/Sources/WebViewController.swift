import UIKit
import WebKit

final class WebViewController: UIViewController {

    private var webView: WKWebView!
    private var pendingExportURL: URL?
    private var errorView: UIView?
    /// 本地服务恢复期间的自动重试次数（限制次数，避免无限刷新）
    private var autoRetryCount = 0

    override var preferredStatusBarStyle: UIStatusBarStyle { .darkContent }
    override var prefersStatusBarHidden: Bool { false }

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = UIColor(red: 0.949, green: 0.957, blue: 0.976, alpha: 1.0)

        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.dataDetectorTypes = []
        configuration.websiteDataStore = .default()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        // 网页发现本地服务失联时可主动请求原生重建（见 index.html 的 recover）。
        // 用弱引用的中转对象转发，避免 WKUserContentController 与控制器互相持有。
        let userContentController = WKUserContentController()
        userContentController.add(WeakScriptMessageHandler(self), name: "repair")
        configuration.userContentController = userContentController

        let webView = WKWebView(frame: view.bounds, configuration: configuration)
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = false
        // 安全区完全交给页面 CSS 的 env(safe-area-inset-*) 处理，避免双重留白
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.showsVerticalScrollIndicator = false
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        if #available(iOS 16.4, *) {
            webView.isInspectable = true   // 可用 Safari 网页检查器排查白屏问题
        }
        view.addSubview(webView)
        self.webView = webView

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(appDidBecomeActive(_:)),
                                               name: UIApplication.didBecomeActiveNotification,
                                               object: nil)

        loadShell()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Loading

    private func loadShell() {
        guard let port = LocalWebServer.shared.ensureRunning(),
              let url = URL(string: "http://127.0.0.1:\(port)/index.html") else {
            scheduleAutoRetry()
            return
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("AITrainer3/1.0", forHTTPHeaderField: "User-Agent")
        webView.load(request)
    }

    /// App 长时间在后台时，iOS 可能回收本地监听 socket；回到前台先重建再决定是否重载页面。
    @objc private func appDidBecomeActive(_ note: Notification) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let port = LocalWebServer.shared.ensureRunning()
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard port != nil else {
                    self.showError("本地题库服务未能启动，请点「重新加载」。")
                    return
                }
                if self.errorView != nil {
                    self.autoRetryCount = 0
                    self.hideError()
                    self.loadShell()
                    return
                }
                // 内容进程或页面在后台被回收时，这里能兜住「白页没有反应」的情况
                self.probePage()
            }
        }
    }

    private func probePage() {
        webView.evaluateJavaScript("(function(){try{return document.body?document.body.children.length:0}catch(e){return 0}})()") { [weak self] value, _ in
            guard let self = self else { return }
            let count = (value as? NSNumber)?.intValue ?? 0
            if count == 0 { self.loadShell() }
        }
    }

    private func hideError() {
        errorView?.removeFromSuperview()
        errorView = nil
    }

    private func showError(_ message: String) {
        errorView?.removeFromSuperview()

        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.backgroundColor = UIColor(red: 0.949, green: 0.957, blue: 0.976, alpha: 1.0)
        view.addSubview(container)
        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            container.topAnchor.constraint(equalTo: view.topAnchor),
            container.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.numberOfLines = 0
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 15)
        label.textColor = UIColor(white: 0.35, alpha: 1)
        label.text = message
        container.addSubview(label)

        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setTitle("重新加载", for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        button.addTarget(self, action: #selector(retry), for: .touchUpInside)
        container.addSubview(button)

        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor, constant: -30),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 40),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -40),
            button.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            button.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 18)
        ])

        errorView = container
    }

    @objc private func retry() {
        autoRetryCount = 0
        hideError()
        loadShell()
    }

    /// 本地服务刚被重建时第一次请求可能仍然失败，做几次退避的自动重试，
    /// 避免用户看到 127.0.0.1 错误页后只能杀进程。
    private func scheduleAutoRetry() {
        guard autoRetryCount < 4 else {
            showError("本地题库加载失败，请点「重新加载」。")
            return
        }
        autoRetryCount += 1
        let delay = 0.4 * Double(autoRetryCount)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self else { return }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let port = LocalWebServer.shared.ensureRunning()
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if port != nil { self.loadShell() }
                    else { self.scheduleAutoRetry() }
                }
            }
        }
    }

    // MARK: - Export helpers

    private func presentShareSheet(for url: URL) {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.maxY - 80, width: 1, height: 1)
        }
        present(controller, animated: true)
    }

    private func alert(_ title: String, _ message: String) {
        let controller = UIAlertController(title: title, message: message, preferredStyle: .alert)
        controller.addAction(UIAlertAction(title: "好", style: .default))
        present(controller, animated: true)
    }
}

// MARK: - 网页 → 原生：请求修复本地服务

/// WKUserContentController 会强持有 message handler，
/// 这里包一层弱引用，避免 WebViewController 永远不释放。
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

extension WebViewController: WKScriptMessageHandler {

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == "repair" else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let port = LocalWebServer.shared.ensureRunning()
            DispatchQueue.main.async {
                guard let self = self else { return }
                if port != nil, self.errorView != nil {
                    self.autoRetryCount = 0
                    self.hideError()
                    self.loadShell()
                }
            }
        }
    }
}

// MARK: - WKNavigationDelegate

extension WebViewController: WKNavigationDelegate {

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {

        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }

        // 导出学习记录（Blob 下载）
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
            return
        }
        if let scheme = url.scheme?.lowercased(), scheme == "blob" || scheme == "data" {
            decisionHandler(.download)
            return
        }

        switch (url.scheme ?? "").lowercased() {
        case "http", "https":
            if url.host == "127.0.0.1" || url.host == "localhost" {
                decisionHandler(.allow)
            } else {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
            }
        case "about", "file":
            decisionHandler(.allow)
        case "tel", "mailto", "sms":
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
        default:
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView,
                 navigationAction: WKNavigationAction,
                 didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView,
                 navigationResponse: WKNavigationResponse,
                 didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleNavigationFailure(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleNavigationFailure(error)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        autoRetryCount = 0
        hideError()
    }

    /// WKWebView 的内容进程会在内存紧张 / 长时间后台后被系统回收，
    /// 此时页面只剩一片白，必须主动重新加载。
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loadShell()
    }

    private func handleNavigationFailure(_ error: Error) {
        let nsError = error as NSError
        // 页面内跳转被取消属于正常现象
        if nsError.code == NSURLErrorCancelled { return }

        // iframe（app-a / app-b）里的失败交给网页自己重试；
        // 只有外壳页面失败才需要走原生兜底，否则会把整个界面盖住。
        if let url = failingURL(in: nsError), !isShellURL(url) { return }

        scheduleAutoRetry()
    }

    private func failingURL(in error: NSError) -> URL? {
        if let url = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL { return url }
        if let string = error.userInfo[NSURLErrorFailingURLStringErrorKey] as? String {
            return URL(string: string)
        }
        return nil
    }

    private func isShellURL(_ url: URL) -> Bool {
        guard let host = url.host, host == "127.0.0.1" || host == "localhost" else { return false }
        let last = url.lastPathComponent
        return last.isEmpty || last == "index.html"
    }
}

// MARK: - WKUIDelegate

extension WebViewController: WKUIDelegate {

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let controller = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        controller.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
        present(controller, animated: true)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        let controller = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        controller.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
        controller.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
        present(controller, animated: true)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        let controller = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        controller.addTextField { field in field.text = defaultText }
        controller.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(nil) })
        controller.addAction(UIAlertAction(title: "确定", style: .default) { _ in
            completionHandler(controller.textFields?.first?.text)
        })
        present(controller, animated: true)
    }

    // 说明：iOS 的 WKWebView 原生支持 <input type="file">（点击后会弹出系统「文件」选择器），
    // 无需实现 runOpenPanelWith。该代理方法依赖的 WKOpenPanelParameters 在 iOS 18.4 才引入，
    // 为了让 App 兼容 iOS 15+，这里刻意不实现。
}

// MARK: - WKDownloadDelegate

extension WebViewController: WKDownloadDelegate {

    func download(_ download: WKDownload,
                  decideDestinationUsing response: URLResponse,
                  suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("exports", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var name = suggestedFilename.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = "学习记录.json" }
        name = name.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")

        let destination = directory.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: destination)

        pendingExportURL = destination
        completionHandler(destination)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let url = pendingExportURL else { return }
        pendingExportURL = nil
        presentShareSheet(for: url)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        pendingExportURL = nil
        alert("导出失败", error.localizedDescription)
    }
}
