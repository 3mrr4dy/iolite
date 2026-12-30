import AppKit
import WebKit

/// The normal Hermes login lives in a separate view with no app bridge. Only the
/// WebKit cookie store is shared. Dismissal never mutates the current chat.
@MainActor
final class SignIn: NSObject, WKNavigationDelegate {
    private let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 530),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let login: WKWebView
    private var completed: ((Bool) -> Void)?
    private var checking = false

    init(store: WKWebsiteDataStore) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        login = WKWebView(frame: .zero, configuration: config)
        super.init()
        login.navigationDelegate = self
        sheet.title = "Sign in to Hermes"
        sheet.isReleasedWhenClosed = false
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(close))
        cancel.keyEquivalent = "\u{1b}"
        let done = NSButton(title: "Continue", target: self, action: #selector(check))
        let row = NSStackView(views: [cancel, done])
        let content = NSView()
        for view in [login, row] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        sheet.contentView = content
        NSLayoutConstraint.activate([
            login.topAnchor.constraint(equalTo: content.topAnchor), login.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            login.trailingAnchor.constraint(equalTo: content.trailingAnchor), login.bottomAnchor.constraint(equalTo: row.topAnchor, constant: -12),
            row.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            row.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12)
        ])
    }

    func present(in window: NSWindow, completion: @escaping (Bool) -> Void) {
        guard window.attachedSheet == nil else { return }
        completed = completion
        window.beginSheet(sheet) { [weak self] result in
            let next = self?.completed
            self?.completed = nil
            self?.login.stopLoading()
            next?(result == .OK)
        }
        login.load(URLRequest(url: DesktopOrigin.login))
    }

    @objc private func close() {
        sheet.sheetParent?.endSheet(sheet, returnCode: .cancel)
    }

    @objc private func check() {
        guard completed != nil, !checking, let url = login.url, DesktopOrigin.belongs(url, to: DesktopOrigin.login) else { return }
        checking = true
        login.callAsyncJavaScript("return (await fetch('/api/auth/me', { cache:'no-store' })).ok", arguments: [:], in: nil, in: .defaultClient) { [weak self] result in
            guard let self else { return }
            checking = false
            if case .success(let ok) = result, ok as? Bool == true {
                sheet.sheetParent?.endSheet(sheet, returnCode: .OK)
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { check() }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, url.absoluteString == "about:blank" || DesktopOrigin.belongs(url, to: DesktopOrigin.login)
        else { return decisionHandler(.cancel) }
        decisionHandler(.allow)
    }
}
