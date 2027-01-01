import AppKit
import WebKit

/// Scripted conversation checks only run against the bundled, nonpersistent demo.
/// A live check never drives the page, records pixels, or reads chat contents.
@MainActor enum DesktopChecks {
    struct Failure: Error { let step: String }

    static func start(_ app: Application) {
        #if DESKTOP_CHECKS
        if CommandLine.arguments.contains("--inspect-demo") && app.demo {
            if let bounds = NSScreen.main?.visibleFrame { app.window.setFrame(bounds, display: true) }
            return
        }
        if CommandLine.arguments.contains("--check-login"), !app.demo {
            checkLogin(app)
            return
        }
        #endif
        guard app.demo, !app.web.configuration.websiteDataStore.isPersistent else { return }
        let view = app.web!
        view.configuration.userContentController.addUserScript(WKUserScript(source: """
            window.problems=[];
            window.addEventListener('error',e=>problems.push((e.message||e.target.tagName)?.slice(0,120)),true);
            window.addEventListener('unhandledrejection',e=>problems.push(String(e.reason).slice(0,120)));
            window.addEventListener('securitypolicyviolation',e=>problems.push(e.violatedDirective+' '+e.blockedURI));
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        Task {
            do {
                try await run(view)
                print("PASS")
                fflush(stdout)
                NSApp.terminate(nil)
            } catch {
                print("FAILED", error)
                print((try? await view.evaluateJavaScript("JSON.stringify([location.pathname,window.problems?.slice(0,5),document.body?.innerText?.slice(0,300)])")) ?? "no page")
                try? await capture(view,"failure")
                fflush(stdout)
                exit(1)
            }
        }
    }
    // No URLs, message text, account identifiers or images leave the live view.
    static func connection(_ web: WKWebView) {
        Task {
            var status = "timeout"
            for _ in 0..<80 {
                if let result = try? await web.evaluateJavaScript("""
                    (() => {
                      if (!document.querySelector('#root')?.firstElementChild) return 'loading'
                      const signIn = document.querySelector('main button')
                      if (signIn?.textContent === 'Sign In') return 'login-required'
                      if (signIn?.textContent === 'Try Again') return 'offline'
                      return window.usualConnectionState?.() || 'loading'
                    })()
                    """) as? String, ["login-required","offline","gateway-signin-required","online","connecting"].contains(result) {
                    status = result
                    if result != "connecting" { break }
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
            print("iolite status:", status)
            if status == "online", let window = web.window,
               let bridge = MacWorkBridge(window: window, web: web) {
                print("Mac action connection:", await bridge.diagnose())
                if bridge.policy.userAccount {
                    let session = MacCommandSession(userAccount: true)
                    defer { session.close() }
                    let trusted = try? await session.accessibility()
                    print("Mac window screenshots:", CGPreflightScreenCaptureAccess() ? "ready" : "permission required")
                    print("Mac window access:", trusted.map { $0 ? "ready" : "permission required" } ?? "unavailable")
                } else {
                    print("Mac window access: project mode")
                }
            }
            fflush(stdout)
            NSApp.terminate(nil)
        }
    }

    #if DESKTOP_CHECKS
    // Run against a signed-out, isolated bundle only. Do not enter credentials
    // or dump the contents of the gateway page.
    private static func checkLogin(_ app: Application) {
        Task {
            let main = app.web!
            for _ in 0..<30 {
                if (try? await main.evaluateJavaScript("document.querySelector('main button')?.innerText === 'Sign In'")) as? Bool == true {
                    print("PASS relay requires sign-in")
                    _ = try? await main.evaluateJavaScript("document.querySelector('main button').click()")
                    break
                }
                try? await Task.sleep(for: .milliseconds(300))
            }
            for _ in 0..<30 {
                if let sheet = app.window.attachedSheet,
                   let auth = sheet.contentView?.subviews.compactMap({ $0 as? WKWebView }).first,
                   let url = auth.url, DesktopOrigin.belongs(url, to: DesktopOrigin.login),
                   (try? await auth.evaluateJavaScript("!!document.querySelector('input[type=password]') && document.querySelector('#submit')?.disabled === false && !window.webkit?.messageHandlers?.usualDesktop && !window.webkit?.messageHandlers?.macAlerts")) as? Bool == true {
                    print("PASS sign-in form has no privileged bridge")
                    if (try? await auth.evaluateJavaScript("document.querySelector('#language').click(); document.querySelector('#reveal').click(); document.querySelector('#password').type === 'text' && document.documentElement.dir === (document.documentElement.lang === 'ar' ? 'rtl' : 'ltr')")) as? Bool != true {
                        print("FAIL sign-in controls"); exit(1)
                    }
                    print("PASS language and password controls")
                    app.window.endSheet(sheet, returnCode: .cancel)
                    try? await Task.sleep(for: .milliseconds(250))
                    if app.window.attachedSheet == nil { print("PASS cancel"); fflush(stdout); NSApp.terminate(nil); return }
                }
                try? await Task.sleep(for: .milliseconds(300))
            }
            print("FAIL login flow"); fflush(stdout); exit(1)
        }
    }

    #endif

    static func capture(_ web: WKWebView, _ label: String) async throws {
        let shot = try await web.takeSnapshot(configuration: nil)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(label + ".png")
        let bits = NSBitmapImageRep(data: shot.tiffRepresentation!)!
        try bits.representation(using: .png, properties: [:])!.write(to: url)
        print("snapshot", url.path)
    }
    static func run(_ w: WKWebView) async throws {
        func js(_ expr: String) async throws {
            _ = try await w.evaluateJavaScript(expr + "; void 0")
        }
        func expect(_ expr: String) async throws {
            for _ in 0..<100 {
                if (try? await w.evaluateJavaScript("!!(" + expr + ")")) as? Bool == true { print("OK",expr);return }
                try await Task.sleep(for: .milliseconds(55))
            }
            throw Failure(step: expr)
        }
        let editor = "document.querySelector('textarea[data-typing-target]')"
        try await expect("document.querySelector('[role=log] [data-row-id]') && " + editor)
        try await js("""
          window.q=s=>document.querySelector(s);
          window.mode=s=>q('[aria-label="Conversation mode"] button[aria-label="'+s+'"]').click();
          window.fill=(i,v)=>{Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(i,v);i.dispatchEvent(new Event('input',{bubbles:true}))};
          window.editor=()=>\(editor);
          window.first=()=>q('textarea[aria-label="First message"]');
          fill(editor(),'رسالة تجريبية على الماك')
        """)
        try await expect("editor().value.includes('الماك') && getComputedStyle(editor()).direction==='rtl'")
        #if DESKTOP_CHECKS
        if CommandLine.arguments.contains("--check-draft") {
            let draft = WindowDraft(w)
            let inspect = ["inspect", MacWindowActions.ownApp]
            let occupied = try await draft.handle(inspect)
            guard occupied.contains("already contains") else { throw Failure(step: occupied) }
            try await js("fill(editor(),'')")
            try await expect("editor().value === ''")
            let available = try await draft.handle(inspect)
            guard let ref = available.split(separator: "[").last?.split(separator: "]").first,
                ref.hasPrefix("draft_") else { throw Failure(step: available) }
            let args = ["set_text", MacWindowActions.ownApp, String(ref), "أهلاً يا iolite"]
            let result = try await draft.handle(args)
            guard result.contains("Nothing was sent") else { throw Failure(step: result) }
            try await expect("editor().value === 'أهلاً يا iolite' && !q('[role=log]').innerText.includes('أهلاً يا iolite')")
            try await js("fill(editor(),'')")
            try await expect("editor().value === ''")
            do {
                _ = try await draft.handle(args)
                throw Failure(step: "replayed draft reference")
            } catch MacCommandSession.Failure.window("stale_reference") {}
            return
        }
        if CommandLine.arguments.contains("--check-picture") {
            try await expect("q('button.media-tile[data-picture]')")
            try await js("window.tile=q('button.media-tile[data-picture]'); tile.scrollIntoView({block:'center',behavior:'instant'})")
            try await expect("tile.hasAttribute('data-drawn')")
            try await Task.sleep(for: .milliseconds(350))
            for delay in [340, 40, 100, 350] {
                try await js("""
                    tile.dispatchEvent(new WheelEvent('wheel',{bubbles:true,deltaY:-600}));
                    tile.scrollIntoView({block:'center',behavior:'instant'});
                    tile.click()
                """)
                try await expect("q('.picture-room img')?.naturalWidth > 0")
                try await Task.sleep(for: .milliseconds(delay))
                if delay == 350 {
                    try await js(#"q('.picture-room [aria-label="Zoom In"]').click()"#)
                    try await Task.sleep(for: .milliseconds(230))
                }
                // Inspect the exit keyframe synchronously. An occluded WebKit
                // window may throttle frame callbacks until after dismissal.
                try await js("""
                    (() => {
                      const image=q('.picture-room img');
                      const w=image.offsetWidth, h=image.offsetHeight;
                      const bounds=tile.getBoundingClientRect();
                      const scale=Math.max(bounds.width/w,bounds.height/h);
                      window.exitScale=null;
                      const animate=image.animate.bind(image);
                      image.animate=(frames,opts)=>{
                        if(opts.fill==='both') {
                          window.exitScale=new DOMMatrix(frames.at(-1).transform).a;
                        }
                        return animate(frames, opts)
                      };
                      window.expectedScale=bounds.bottom<=48 || bounds.top>=innerHeight-48 ? 0.96 : scale;
                      q('.picture-room button[aria-label=Close]').click();
                    })()
                """)
                try await expect("!q('.picture-room') && !tile.hasAttribute('data-lifted')")
                try await expect("tile.isConnected && getComputedStyle(tile.querySelector('img')).visibility==='visible'")
                try await expect("matchMedia('(prefers-reduced-motion: reduce)').matches || Math.abs(exitScale - expectedScale)<0.002")
            }
            try await capture(w, "picture-closed")
            try await expect("problems.length===0")
            return
        }
        if CommandLine.arguments.contains("--check-phone") || CommandLine.arguments.contains("--check-settings") {
            try await SettingsChecks.run(w, phoneOnly: CommandLine.arguments.contains("--check-phone"))
            return
        }
        if CommandLine.arguments.contains("--check-workspace") {
            w.pageZoom = 1.25
            (w.window as? ConversationWindow)?.syncHeader()
            try await js("mode('Sessions')")
            try await expect("first() && q('aside [data-sidebar-toggle]')")
            try await Task.sleep(for: .milliseconds(460))
            try await HeaderChecks.newButton(w)
            if CommandLine.arguments.contains("--check-models") {
                try await HeaderChecks.modelPanel(w, label: "Model for this session", photo: "model-picker")
            }
            try await HeaderChecks.newSession(w)
            try await js("fill(first(),'خطة الأسبوع')")
            try await expect("q('button[aria-label=\"Send first message\"]')")
            try await js("q('button[aria-label=\"Send first message\"]').click()")
            try await expect("q('[role=log] [data-row-id]') && editor() && document.querySelectorAll('[data-session-row]').length===1")
            try await Task.sleep(for: .seconds(2))
            try await HeaderChecks.send(w)
            if CommandLine.arguments.contains("--check-models") {
                try await HeaderChecks.modelPanel(w, label: "Model and context", photo: "session-model")
            }
            try await expect("problems.length===0")
            return
        }
        if CommandLine.arguments.contains("--check-resize") {
            try await HeaderChecks.drag(w)
            try await js("mode('Sessions')")
            try await expect("q('aside[aria-label=Sessions] [role=separator]')")
            try await HeaderChecks.drag(w)
            return
        }
        #endif
        if Bundle.main.urls(forResourcesWithExtension: "woff2", subdirectory: "Web/assets")?.contains(where: { $0.lastPathComponent.hasPrefix("whatsapp-sans-") }) == true {
            try await expect("[...document.fonts].some(f=>f.family.includes('WhatsApp') && f.status==='loaded')")
        }
        try await Task.sleep(for: .milliseconds(400))
        try await expect("q('.chat-name-content') && getComputedStyle(q('.chat-name-content')).opacity==='1'")
        try await expect("q('.composer-main[data-kind=send] .composer-main-icon[data-shown]') && getComputedStyle(q('.composer-main-icon[data-shown]')).opacity==='1'")
        try await capture(w, "bot")
        try await js("q('article.message-row [aria-label=More]').dispatchEvent(new PointerEvent('pointerdown',{bubbles:true,button:0,pointerType:'mouse'}))")
        try await expect("q('[role=menuitem]')")
        try await Task.sleep(for: .milliseconds(260))
        try await js("q('[role=menuitem]').dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}))")
        try await expect("!q('[role=menu]')")
        let view = NSApp.mainMenu!.item(withTitle: "View")!.submenu!
        let initial = w.pageZoom
        let originalWidth = try await w.evaluateJavaScript("innerWidth") as? Int ?? 0
        view.performActionForItem(at: view.indexOfItem(withTitle: "Zoom In"))
        guard w.pageZoom > initial else { throw Failure(step: "zoom") }
        try await expect("innerWidth<\(originalWidth)")
        view.performActionForItem(at: view.indexOfItem(withTitle: "Actual Size"))
        try await expect("innerWidth===\(originalWidth)")
        #if DESKTOP_CHECKS
        // Real WebKit, isolated storage: the transcript uses a shared floating hint,
        // and the picker mounts only on demand.
        try await js("""
          window.action = name=>[...document.querySelectorAll('article.message-row button[aria-label="'+name+'"]')].findLast(button=>button.offsetWidth>0)
        """)
        // Restoring zoom may still resize the log and cancel the previous hover.
        try await Task.sleep(for: .milliseconds(550))
        try await expect("action('Reply') && action('React')")
        try await js("""
          action('Reply').dispatchEvent(new PointerEvent('pointerover',{bubbles:true,pointerType:'mouse'}))
        """)
        try await expect("q('[data-slot=tooltip-content]')?.textContent.includes('Reply')")
        try await js("action('Reply').dispatchEvent(new PointerEvent('pointerout',{bubbles:true,pointerType:'mouse'}))")
        try await expect("!q('[data-slot=tooltip-content]')")
        // WebKit suspends CSS animations while the window is covered. Dismissing a
        // reaction or a sheet must release the dialog without a foreground frame.
        let hidden = CommandLine.arguments.contains("--check-close-hidden")
        if hidden {
            w.window?.orderOut(nil)
            try await expect("document.hidden && document.documentElement.hasAttribute('data-mac-occluded')")
        }
        try await js("action('React').click()")
        try await expect("q('[role=dialog][aria-label=Reactions] button')")
        try await js("q('[role=dialog][aria-label=Reactions] button').dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}))")
        try await expect("!q('[role=dialog][aria-label=Reactions]')")
        try await js("document.body.dispatchEvent(new KeyboardEvent('keydown',{key:',',code:'Comma',ctrlKey:true,metaKey:true,bubbles:true,cancelable:true}))")
        try await expect("q('[role=tablist][aria-label=Settings]')")
        try await js("q('[role=tablist][aria-label=Settings]').dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}))")
        try await expect("!q('[role=dialog]')")
        if hidden {
            try await expect("document.hidden && editor().value.includes('الماك')")
            return
        }
        try await DraftIntakeChecks.verify(w)
        if CommandLine.arguments.contains("--check-header") {
            try await HeaderChecks.verify(w, sessions: false)
            try await HeaderChecks.switchModes(w)
        }
        #endif
        try await js("mode('Sessions')")
        try await expect("q('aside [aria-label=\u{22}New session\u{22}]')")
        #if DESKTOP_CHECKS
        if CommandLine.arguments.contains("--check-header") { try await HeaderChecks.verify(w, sessions: true) }
        #endif
        for _ in 0..<4 {
            try await js("q('aside [aria-label=\u{22}New session\u{22}]').click()")
            try await Task.sleep(for: .milliseconds(90))
        }
        try await expect("first() && !q('[data-session-row]')")
        #if DESKTOP_CHECKS
        if CommandLine.arguments.contains("--check-header") { try await HeaderChecks.newSession(w) }
        #endif
        try await js("fill(first(),'خطة الأسبوع')")
        try await expect("!q('button[aria-label=\u{22}Send first message\u{22}][aria-disabled=true]')")
        try await js("q('button[aria-label=\u{22}Send first message\u{22}]').click()")
        try await expect("document.querySelectorAll('[data-session-row]').length===1 && location.pathname.includes('/sessions/')")
        try await Task.sleep(for: .milliseconds(1100))
        try await expect("q('[role=log] [data-row-id]') && editor()")
        try await expect("q('main').innerText.includes('خطة الأسبوع')")
        try await Task.sleep(for: .seconds(2))
        try await expect("q('.session-pane') && getComputedStyle(q('.session-pane')).opacity==='1'")
        try await expect("!q('.working-row [role=status]') || getComputedStyle(q('.working-row [role=status]')).opacity==='1'")
        try await capture(w, "session")
        #if DESKTOP_CHECKS
        if CommandLine.arguments.contains("--check-header") || CommandLine.arguments.contains("--check-background") { try await HeaderChecks.send(w) }
        #endif
        try await js("mode('Bots')")
        try await expect("editor()?.value.includes('الماك')")
        try await expect("problems.length===0")
    }
}
