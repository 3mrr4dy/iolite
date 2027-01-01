import Foundation
import WebKit
import UniformTypeIdentifiers

/// HTML runs at the existing relay origin so HTTP, WebSockets, IndexedDB and the
/// router need no desktop fork. Only signed app resources supply scripts and CSS.
enum DesktopOrigin {
    static let relay = URL(string: "http://localhost:9186/")!
    static let login = URL(string: "http://localhost:9186/login")!
    static let scheme = "usualassets"

    static func belongs(_ url: URL, to root: URL = relay) -> Bool {
        url.scheme == root.scheme && url.host == root.host && url.port == root.port &&
            url.user == nil && url.password == nil
    }

    static func route(_ url: URL) -> Bool {
        guard belongs(url) else { return false }
        let path = url.path
        return path == "/" || path.hasPrefix("/g/") || path == "/settings" || path.hasPrefix("/settings/")
    }

    static func policy(demo: Bool) -> String {
        let network = demo ? "usualassets: data: blob:" : "'self' ws://localhost:9186 usualassets: data: blob:"
        let local = demo ? "" : "'self'"
        return [
            "default-src 'none'", "script-src usualassets: 'wasm-unsafe-eval'",
            "style-src usualassets: 'unsafe-inline'", "font-src usualassets: data:",
            "img-src \(local) usualassets: data: blob:", "media-src \(local) usualassets: blob: data:",
            "connect-src \(network)", "frame-src \(local) blob: data:", "object-src blob:",
            "worker-src usualassets: blob:", "frame-ancestors 'none'", "base-uri 'none'", "form-action 'none'"
        ].joined(separator: "; ")
    }
}

final class BundleAssets: NSObject, WKURLSchemeHandler {
    private let root: URL
    init(_ root: URL) { self.root = root.resolvingSymlinksInPath() }

    func resource(_ url: URL) -> URL? {
        guard url.scheme == DesktopOrigin.scheme, url.host == "bundle",
              url.user == nil, url.password == nil, url.port == nil,
              url.path.hasPrefix("/assets/") || ["/icon-192.png", "/icon-512.png", "/manifest.webmanifest"].contains(url.path)
        else { return nil }
        let file = root.appendingPathComponent(url.path).standardizedFileURL.resolvingSymlinksInPath()
        guard file.path.hasPrefix(root.path + "/"), file.pathExtension != "map" else { return nil }
        return file
    }

    func load(in web: WKWebView, at url: URL, demo: Bool) throws {
        guard DesktopOrigin.route(url),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [
                "Content-Type": "text/html; charset=utf-8",
                "Content-Security-Policy": DesktopOrigin.policy(demo: demo),
                "Cache-Control": "no-store",
                "Referrer-Policy": "no-referrer"
              ]) else { throw URLError(.badURL) }
        let html = try Data(contentsOf: root.appendingPathComponent("index.html"))
        web.loadSimulatedRequest(URLRequest(url: url), response: response, responseData: html)
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, let file = resource(url),
              let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let type = ["js": "text/javascript", "css": "text/css", "woff2": "font/woff2",
                    "webmanifest": "application/manifest+json"][file.pathExtension]
            ?? UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let headers = ["Content-Type": type, "Access-Control-Allow-Origin": "http://localhost:9186",
                       "X-Content-Type-Options": "nosniff", "Cache-Control": "public, max-age=31536000, immutable"]
        guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers)
        else { task.didFailWithError(URLError(.badServerResponse)); return }
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    // All files are local and served synchronously. No task survives start().
    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}
