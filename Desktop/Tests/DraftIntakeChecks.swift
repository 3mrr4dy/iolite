#if DESKTOP_CHECKS
import AppKit
import WebKit

/// Screen pictures into the demo's draft, from a drawn image. The system chooser is compiled out here.
@MainActor
enum DraftIntakeChecks {
    /// Call with Forge's demo chat open and nothing over it. Leaves its box without files.
    static func verify(_ web: WKWebView) async throws {
        guard !web.configuration.websiteDataStore.isPersistent else { throw DesktopChecks.Failure(step: "demo window") }
        let forge = "/g/demo-work/c/forge"
        try await wait(web, "location.pathname === '\(forge)' && document.querySelector('[data-draft-target]')")
        let before = try await latestUserMessage(web)
        let image = try drawn(width: 3000, height: 1000)

        func expect(_ step: String, _ wanted: DraftIntake.Outcome, _ kind: DraftIntake.Kind = .window,
                    files: Int, _ intake: DraftIntake) async throws {
            let outcome = await intake.take(kind)
            try await Task.sleep(for: .milliseconds(200))
            let count = try await web.evaluateJavaScript(chips + ".length") as? Int
            print("draft intake", step, outcome, count ?? -1)
            guard outcome == wanted, count == files else { throw DesktopChecks.Failure(step: "draft intake: " + step) }
        }

        try await expect("cancelled", .cancelled, files: 0, DraftIntake(webView: web, show: {}, capture: { _ in nil }))
        try await expect("failed", .failed, files: 0,
                         DraftIntake(webView: web, show: {}, capture: { _ in throw CocoaError(.featureUnsupported) }))
        try await expect("too large", .tooLarge, files: 0,
                         DraftIntake(webView: web, show: {}, capture: { _ in image }, byteLimit: 10))
        try await expect("area cancelled", .cancelled, .area, files: 0,
                         DraftIntake(webView: web, show: {}, capture: { _ in image }, crop: { _ in nil }))
        try await expect("switched chat", .switchedChat, files: 0, DraftIntake(webView: web, show: {}, capture: { _ in
            _ = try await web.evaluateJavaScript("""
                window.intakeFrom = document.querySelector('[data-draft-target]').dataset.draftTarget;
                history.pushState(null, '', '/g/demo-work/c/scribe'); dispatchEvent(new PopStateEvent('popstate')); void 0
                """)
            try await wait(web, "document.querySelector('[data-draft-target]') && document.querySelector('[data-draft-target]').dataset.draftTarget !== window.intakeFrom")
            return image
        }))
        _ = try await web.evaluateJavaScript("history.pushState(null, '', '\(forge)'); dispatchEvent(new PopStateEvent('popstate')); void 0")
        try await wait(web, "document.querySelector('[data-draft-target]')?.dataset.draftTarget === window.intakeFrom")
        try await expect("back in the first chat", .cancelled, files: 0, DraftIntake(webView: web, show: {}, capture: { _ in nil }))

        try await expect("window", .added, files: 1, DraftIntake(webView: web, show: {}, capture: { _ in image }))
        try await expect("area", .added, .area, files: 2, DraftIntake(webView: web, show: {}, capture: { _ in image }, crop: {
            $0.cropping(to: CGRect(x: 0, y: 0, width: 300, height: 200))
        }))
        guard let png = DraftIntake.png(image), let bits = NSBitmapImageRep(data: png),
              bits.pixelsWide == DraftIntake.maxPixels, png.count < DraftIntake.maxBytes
        else { throw DesktopChecks.Failure(step: "draft intake: scaled picture") }
        // A draft only: nothing went to the chat.
        // The number of mounted rows changes as we switch chats and the composer grows.
        guard before != nil, try await latestUserMessage(web) == before else { throw DesktopChecks.Failure(step: "draft intake: sent by itself") }

        try await wait(web, "editor()?.value.includes('الماك')")
        for _ in 0..<2 {
            _ = try await web.evaluateJavaScript("\(chips)[0]?.click(); void 0")
            try await Task.sleep(for: .milliseconds(400))
        }
        try await wait(web, chips + ".length === 0")
    }

    private static let chips = "document.querySelectorAll('.composer-files button[aria-label^=\"Remove \"]')"

    private static func latestUserMessage(_ web: WKWebView) async throws -> String? {
        try await web.evaluateJavaScript("""
            Array.from(document.querySelectorAll('[role=log] [data-quote-author="You"]')).at(-1)?.dataset.itemId
            """) as? String
    }

    private static func wait(_ web: WKWebView, _ condition: String) async throws {
        for _ in 0..<100 {
            if (try? await web.evaluateJavaScript("!!(\(condition))")) as? Bool == true { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw DesktopChecks.Failure(step: condition)
    }

    private static func drawn(width: Int, height: Int) throws -> CGImage {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw DesktopChecks.Failure(step: "synthetic picture") }
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else { throw DesktopChecks.Failure(step: "synthetic picture") }
        return image
    }
}
#endif
