import AppKit
import WebKit

/// The normal Hermes login lives in a separate view with no app bridge. Only the
/// WebKit cookie store is shared. Dismissal never mutates the current chat.
@MainActor
final class SignIn: NSObject, WKNavigationDelegate {
    private let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 552),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let login: WKWebView
    private var completed: ((Bool) -> Void)?
    private var checking = false
    private let problem = NSTextField(labelWithString: "Can’t reach the sign-in page.")
    private let retry = NSButton(title: "Try Again", target: nil, action: nil)

    init(store: WKWebsiteDataStore) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        login = WKWebView(frame: .zero, configuration: config)
        super.init()
        login.navigationDelegate = self
        sheet.title = "iolite"
        sheet.isReleasedWhenClosed = false
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(close))
        cancel.keyEquivalent = "\u{1b}"
        retry.target = self
        retry.action = #selector(loadLogin)
        retry.isHidden = true
        problem.isHidden = true
        problem.textColor = .secondaryLabelColor
        let row = NSStackView(views: [problem, retry, cancel])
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
        loadLogin()
    }

    @objc private func loadLogin() {
        problem.isHidden = true
        retry.isHidden = true
        login.load(URLRequest(url: DesktopOrigin.login, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
    }

    private func failed(_ error: Error) {
        guard completed != nil, (error as NSError).code != NSURLErrorCancelled else { return }
        problem.isHidden = false
        retry.isHidden = false
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        failed(URLError(.cannotConnectToHost))
    }

    @objc private func close() {
        sheet.sheetParent?.endSheet(sheet, returnCode: .cancel)
    }

    @objc private func check() {
        guard completed != nil, !checking, let url = login.url, DesktopOrigin.belongs(url, to: DesktopOrigin.login) else { return }
        checking = true
        login.callAsyncJavaScript("const r = await fetch('/api/app', {cache:'no-store', redirect:'error'}); return r.ok && r.headers.get('content-type')?.startsWith('application/json')", arguments: [:], in: nil, in: .defaultClient) { [weak self] result in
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
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        if url == DesktopOrigin.login || url.absoluteString == "about:blank" {
            return decisionHandler(.allow)
        }
        decisionHandler(.cancel)
        // The form validated the cookie, then requested home. Keep the remote document
        // out of the signed chat view. The isolated sheet checks the session independently.
        if url == DesktopOrigin.relay {
            checking = false
            check()
        }
    }
}
