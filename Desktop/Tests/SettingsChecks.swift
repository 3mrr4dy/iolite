#if DESKTOP_CHECKS
    import AppKit
    import WebKit

    @MainActor enum SettingsChecks {
        static func run(_ web: WKWebView, phoneOnly: Bool) async throws {
            guard !web.configuration.websiteDataStore.isPersistent,
                let window = web.window, let menu = NSApp.mainMenu?.items.first?.submenu,
                let item = menu.item(withTitle: "Settings…"), item.keyEquivalent == ",",
                !menu.items.contains(where: {
                    [
                        "Connect Phone by QR…", "Use Quick Message Shortcut",
                        "Mac Actions…", "Sign In", "Allow Mac Action Requests",
                    ].contains($0.title)
                })
            else { throw DesktopChecks.Failure(step: "app menu") }
            func expect(_ expr: String) async throws {
                for _ in 0..<90 {
                    if (try? await web.evaluateJavaScript("!!(\(expr))")) as? Bool == true { print("OK", expr); return }
                    try await Task.sleep(for: .milliseconds(50))
                }
                throw DesktopChecks.Failure(step: expr)
            }
            func js(_ expr: String) async throws { _ = try await web.evaluateJavaScript(expr + "; void 0") }
            func click(_ expr: String) async throws {
                try await expect(expr)
                try await js("(\(expr)).scrollIntoView({block:'nearest',behavior:'instant'})")
                try await Task.sleep(for: .milliseconds(260))
                let coords = try await web.evaluateJavaScript(
                    """
                    (()=>{const el=(\(expr)); const r=el.getBoundingClientRect()
                     return [r.x+r.width/2,r.y+r.height/2]})()
                    """)
                guard let xy = coords as? [Double], xy.count == 2 else {
                    throw DesktopChecks.Failure(step: "locate control")
                }
                let point = web.convert(
                    NSPoint(x: xy[0], y: web.isFlipped ? xy[1] : web.bounds.height - xy[1]), to: nil)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    guard
                        let event = NSEvent.mouseEvent(
                            with: type, location: point, modifierFlags: [],
                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                            context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
                    else { throw DesktopChecks.Failure(step: "mouse event") }
                    window.sendEvent(event)
                    try await Task.sleep(for: .milliseconds(45))
                }
            }
            func pick(_ name: String, key: String) async throws {
                try await js(
                    "macButton('\(name)').scrollIntoView({block:'center',behavior:'instant'});macButton('\(name)').focus()"
                )
                try await Task.sleep(for: .milliseconds(250))
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    guard
                        let event = NSEvent.keyEvent(
                            with: type, location: .zero, modifierFlags: [],
                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                            context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false,
                            keyCode: key == "n" ? 45 : 0)
                    else { throw DesktopChecks.Failure(step: "keyboard selection") }
                    window.sendEvent(event)
                }
            }
            menu.update()
            guard item.isEnabled else { throw DesktopChecks.Failure(step: "Settings unavailable") }
            menu.performActionForItem(at: menu.index(of: item))
            try await expect("q('.settings-window')")
            try await js(
                """
                window.macButton=s=>q('[data-mac-access="'+s+'"]')
                window.computerUse=s=>q('.settings-page button[data-mac-key="'+s+'"]')
                window.tabNamed=s=>[...document.querySelectorAll('[role=tab]')].find(el=>el.textContent.trim()===s)
                window.namedButton=s=>[...document.querySelectorAll('.settings-page button')].find(el=>el.textContent.trim()===s)
                """)
            try await expect("macButton('shortcutOff')")
            try await Task.sleep(for: .milliseconds(350))
            try await DesktopChecks.capture(web, "preferences-general")
            try await click("macButton('shortcutOff')")
            try await expect("macButton('shortcutOn')")
            try await click("namedButton('Connect Phone by QR…')")
            try await expect("q('[role=dialog] img[alt^=\"QR code\"]')?.naturalWidth > 100")
            try await Task.sleep(for: .milliseconds(300))
            try await DesktopChecks.capture(web, "phone-link")
            try await js(
                "document.querySelectorAll('[data-slot=dialog-close]').item(document.querySelectorAll('[data-slot=dialog-close]').length-1)?.click()"
            )
            try await expect("!q('img[alt^=\"QR code\"]') && q('.settings-window')")
            if !phoneOnly {
                try await click("tabNamed('Gateway')")
                try await expect("namedButton('Sign in…')?.disabled")
                try await click("tabNamed('Mac access')")
                try await expect(
                    "macButton('disable') && macButton('account') && !macButton('kind:command') && !macButton('previewOn') && !computerUse('off')"
                )
                try await js("document.documentElement.classList.remove('dark')")
                try await Task.sleep(for: .milliseconds(280))
                try await DesktopChecks.capture(web, "preferences-mac")
                try await js("macButton('disable').click()")
                try await Task.sleep(for: .milliseconds(150))
                try await expect("macButton('disable') && !window.webkit?.messageHandlers?.ioliteMacPreferences")
                try await click("macButton('disable')")
                try await expect("macButton('enable') && !macButton('decision')")
                try await click("macButton('enable')")
                try await expect("macButton('disable')")
                try await click("macButton('account')")
                for _ in 0..<50 where window.attachedSheet == nil { try await Task.sleep(for: .milliseconds(50)) }
                guard let sheet = window.attachedSheet else { throw DesktopChecks.Failure(step: "account sheet") }
                window.endSheet(sheet, returnCode: .alertThirdButtonReturn)
                try await expect(
                    "macButton('project') && macButton('decision').value==='allow' && !macButton('choose')")
                try await js("document.documentElement.classList.add('dark')")
                try await Task.sleep(for: .milliseconds(300))
                try await DesktopChecks.capture(web, "preferences-account")
                try await expect(
                    "!macButton('kind:command') && !macButton('reset') && q('.settings-panel[data-state=active]').scrollHeight <= q('.settings-panel[data-state=active]').clientHeight + 1"
                )
                try await expect("computerUse('foreground').ariaPressed==='true' && macButton('accessibility')")
                // A script on the page can't change the mode; only a real click can.
                try await js("computerUse('background').click()")
                try await Task.sleep(for: .milliseconds(150))
                try await expect("computerUse('foreground').ariaPressed==='true'")
                try await click("computerUse('background')")
                try await expect("computerUse('background').ariaPressed==='true' && macButton('accessibility')")
                try await expect(
                    "q('.settings-panel[data-state=active]').scrollHeight <= q('.settings-panel[data-state=active]').clientHeight + 1"
                )
                try await DesktopChecks.capture(web, "preferences-computer-use")
                try await click("computerUse('off')")
                try await expect("computerUse('off').ariaPressed==='true' && !macButton('accessibility')")
                try await pick("decision", key: "n")
                try await expect("macButton('decision').value==='deny' && computerUse('background').disabled")
                try await click("q('.settings-page button[aria-expanded=false]')")
                try await expect("macButton('kind:command').disabled")
                // Reopen the page to verify the saved default and start a fresh type-ahead search.
                try await click("tabNamed('General')")
                try await expect("macButton('shortcutOn')")
                try await click("tabNamed('Mac access')")
                try await expect("macButton('decision').value==='deny'")
                try await pick("decision", key: "a")
                try await expect("macButton('decision').value==='ask'")
                try await click("q('.settings-page button[aria-expanded=false]')")
                try await expect("macButton('decision').value==='ask' && !macButton('kind:command').disabled && computerUse('off').ariaPressed==='true'")
                try await click("macButton('previewOn')")
                try await expect("macButton('previewOff')")
                try await pick("kind:command", key: "n")
                try await expect("macButton('kind:command').value==='deny'")
                try await DesktopChecks.capture(web, "preferences-rules")
                try await click("tabNamed('General')")
                try await expect("macButton('shortcutOn')")
                try await js(
                    """
                    const field=q('.settings-window input[role=searchbox]');
                    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(field,'صلاحيات الماك')
                    field.dispatchEvent(new Event('input',{bubbles:true}))
                    """)
                try await click(
                    "[...document.querySelectorAll('.settings-window button')].find(el=>el.textContent.includes('Mac access') && el.getAttribute('role')!=='tab')"
                )
                try await expect("macButton('project') && !macButton('kind:command')")
                try await click("q('.settings-page button[aria-expanded=false]')")
                try await expect(
                    "macButton('project') && macButton('previewOff') && macButton('kind:command').value==='deny'")
                try await click("macButton('project')")
                try await expect("macButton('account') && macButton('choose') && !computerUse('off')")
            }
            try await js(
                "q('.settings-window').dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}))"
            )
            try await expect("!q('[role=dialog]') && editor().value.includes('الماك')")
            try await expect("problems.length===0")
        }
    }
#endif
