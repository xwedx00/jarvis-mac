import AppKit
import WebKit

/// The window with the page of the core, and the bridge described in BRIDGE.md. Without a window there is no web view, so
/// that a closed window costs no memory.
@MainActor
final class PageWindow: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    /// A message of the page.
    var onMessage: (([String: Any]) -> Void)?
    /// The page is there and can take events.
    var onLoaded: (() -> Void)?
    var onRetry: (() -> Void)?
    /// The page won't see a key go up any more: it is loaded again, closed, or another window has the keyboard.
    var onAway: (() -> Void)?
    /// The window is open now, or closed.
    var onOpen: ((Bool) -> Void)?

    private var window: NSWindow?
    private var web: WKWebView?
    private let label = NSTextField(wrappingLabelWithString: "")
    private let retry = NSButton(title: "Try again", target: nil, action: nil)
    private var address: CoreAddress?
    private var isLoaded = false
    private var text = "Starting Jarvis…"
    private var canRetry = false

    private static let background = NSColor(srgbRed: 0.02, green: 0.03, blue: 0.05, alpha: 1)

    func show() {
        if window == nil { open() }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func open() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "Jarvis"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Self.background
        window.minSize = NSSize(width: 640, height: 480)
        window.collectionBehavior = [.fullScreenPrimary]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        // Remembers its place from now on, and takes the one from last time.
        window.setFrameAutosaveName("main")

        retry.target = self
        retry.action = #selector(tryAgain)
        retry.bezelStyle = .rounded
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: 14)
        label.isSelectable = true
        label.preferredMaxLayoutWidth = 460

        let content = NSView()
        let notice = NSStackView(views: [label, retry])
        notice.orientation = .vertical
        notice.spacing = 16
        notice.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(notice)
        NSLayoutConstraint.activate([
            notice.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            notice.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            notice.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor, constant: -80),
        ])
        window.contentView = content
        self.window = window
        showNotice()
        load()
        onOpen?(true)
    }

    /// The core answers at this address: show its page.
    func load(_ address: CoreAddress) {
        if self.address == address && isLoaded { return }
        self.address = address
        load()
    }

    /// Instead of the page: what is going on, or what went wrong.
    func notice(_ text: String, canRetry: Bool) {
        self.text = text
        self.canRetry = canRetry
        // A page that is there says itself that the core is gone, and comes back by itself.
        if !isLoaded { showNotice() }
    }

    private func showNotice() {
        label.stringValue = text
        label.isHidden = false
        retry.isHidden = !canRetry
        web?.isHidden = true
    }

    private func load() {
        guard let address, let content = window?.contentView else { return }
        if web == nil {
            let configuration = WKWebViewConfiguration()
            configuration.userContentController.add(self, name: "jarvis")
            configuration.userContentController.addUserScript(
                WKUserScript(source: DoubleSpace.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            let web = WKWebView(frame: content.bounds, configuration: configuration)
            web.autoresizingMask = [.width, .height]
            web.navigationDelegate = self
            web.uiDelegate = self
            web.underPageBackgroundColor = Self.background
            web.isHidden = true
            content.addSubview(web)
            self.web = web
        }
        isLoaded = false
        onAway?()
        web?.load(URLRequest(url: address.url("/", query: ["t": address.token])))
    }

    /// Cmd-R, and after the page's process was ended for its memory.
    func reload() { load() }

    func toggleFullScreen() { window?.toggleFullScreen(nil) }

    @objc private func tryAgain() { onRetry?() }

    /// Calls `window.jarvisNative(event)`.
    func send(_ event: [String: Any]) {
        guard isLoaded, let web, let data = try? JSONSerialization.data(withJSONObject: event) else { return }
        let json = String(decoding: data, as: UTF8.self)
        web.evaluateJavaScript("window.jarvisNative && window.jarvisNative(\(json)); null", completionHandler: nil)
    }

    /// A folder for the workspace, or one file, for example a model.
    func choose(folder: Bool, _ done: @escaping (String) -> Void) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = folder
        panel.canChooseFiles = !folder
        panel.canCreateDirectories = folder
        panel.prompt = "Choose"
        if folder { panel.message = "In this folder Jarvis may read without asking." }
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let url = panel.url { done(url.path) }
        }
    }

    // MARK: Window

    func windowWillClose(_ notification: Notification) {
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "jarvis")
        web?.navigationDelegate = nil
        web?.uiDelegate = nil
        web?.stopLoading()
        web?.removeFromSuperview()
        web = nil
        isLoaded = false
        window = nil
        onAway?()
        onOpen?(false)
    }

    func windowDidResignKey(_ notification: Notification) { onAway?() }

    // MARK: Page

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let frame = message.frameInfo
        guard frame.isMainFrame, frame.securityOrigin.host == "127.0.0.1", frame.securityOrigin.port == address?.port,
              let body = message.body as? [String: Any] else { return }
        onMessage?(body)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .cancel }
        if url.host == "127.0.0.1" && url.port == address?.port { return .allow }
        if url.scheme == "about" || url.scheme == "blob" || url.scheme == "data" { return .allow }
        // The page shows a dev server of this Mac inside itself. Only a click may open the browser from there.
        if let frame = navigationAction.targetFrame, !frame.isMainFrame {
            if url.scheme == "http", url.host == "localhost" || url.host == "127.0.0.1" { return .allow }
            if navigationAction.navigationType != .linkActivated { return .cancel }
        }
        openOutside(url)
        return .cancel
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url { openOutside(url) }
        return nil
    }

    /// Only the web: a page must not start other programs.
    func openOutside(_ url: URL) {
        if url.scheme == "https" || url.scheme == "http" { NSWorkspace.shared.open(url) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoaded = true
        webView.isHidden = false
        label.isHidden = true
        retry.isHidden = true
        onLoaded?()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard (error as? URLError)?.code != .cancelled else { return }
        showNotice()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            if let self, !self.isLoaded { self.load() }
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { reload() }
}
