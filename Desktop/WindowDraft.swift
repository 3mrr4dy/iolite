import WebKit

/// An inspection can issue one short-lived reference to the current empty
/// composer. No chat text or draft is returned through this channel.
@MainActor
final class WindowDraft {
    weak var web: WKWebView?

    init(_ web: WKWebView) { self.web = web }

    func handle(_ arguments: [String]) async throws -> String {
        guard let web, let url = web.url, DesktopOrigin.route(url), url.path.hasPrefix("/g/"),
            web.window?.attachedSheet == nil, !Task.isCancelled,
            MacWindowActions.valid(arguments), arguments[1] == MacWindowActions.ownApp
        else { throw MacCommandSession.Failure.window("window_unavailable") }

        let inspect = arguments[0] == "inspect"
        guard inspect || MacWindowActions.isDraft(arguments) else {
            throw MacCommandSession.Failure.window("policy_denied")
        }
        let reference = inspect ? "draft_" + UUID().uuidString.lowercased() : arguments[2]
        let reply = try await web.callAsyncJavaScript(
            Self.script,
            arguments: ["inspect": inspect, "reference": reference, "text": inspect ? "" : arguments[3],
                        "route": url.absoluteString],
            in: nil, contentWorld: .defaultClient) as? String
        switch reply {
        case "ready": return "Empty chat composer [\(reference)] — set_text creates an unsent draft only."
        case "occupied": return "Chat composer already contains a draft. Leave it unchanged."
        case "unavailable": return "No editable chat composer is visible."
        case "written": return "Draft inserted in the open iolite chat. Nothing was sent."
        case "stale": throw MacCommandSession.Failure.window("stale_reference")
        default: throw MacCommandSession.Failure.window("run_failed")
        }
    }

    private static let script = MacMenus.findBox + """

        const previous = globalThis.ioliteDraft
        delete globalThis.ioliteDraft
        const box = findBox()
        if (location.href !== route || !box?.dataset.draftTarget || !box.closest('main') ||
            box.closest('[inert], [aria-hidden=true]')) return inspect ? 'unavailable' : 'stale'
        if (box.value !== '') return inspect ? 'occupied' : 'stale'
        if (inspect) {
          globalThis.ioliteDraft = {box, route, target:box.dataset.draftTarget, reference, expires:performance.now()+90000}
          return 'ready'
        }
        if (!previous || previous.box !== box || previous.route !== route ||
            previous.target !== box.dataset.draftTarget || previous.reference !== reference ||
            performance.now() > previous.expires) return 'stale'
        box.focus({preventScroll:true})
        if (document.activeElement !== box || box.value || box !== findBox() ||
            location.href !== route || box.dataset.draftTarget !== previous.target) return 'stale'
        if (!document.execCommand('insertText', false, text) && !box.value) {
          box.setRangeText(text, 0, 0, 'end')
          box.dispatchEvent(new InputEvent('input', {bubbles:true, inputType:'insertText', data:text}))
        }
        await new Promise(resolve=>setTimeout(resolve, 70))
        return location.href === route && box.isConnected && box.value === text ? 'written' : 'unverified'
        """
}
