#if DESKTOP_CHECKS
import AppKit
import WebKit

/// Exercise the real titlebar hit targets and DOM together. Synthetic chats only.
@MainActor
enum HeaderChecks {
    /// Send AppKit mouse events to the isolated demo window. DOM-dispatched
    /// PointerEvents cannot exercise WebKit's native selection or capture.
    static func drag(_ web: WKWebView) async throws {
        guard let window = web.window as? ConversationWindow,
              !web.configuration.websiteDataStore.isPersistent else { throw DesktopChecks.Failure(step: "demo drag") }
        // Our simulated drag does not hold the actual mouse button. Ordinary
        // hover events from the physical mouse must not join the captured drag.
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { event in
            event.window === window ? nil : event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        web.pageZoom = 1.5
        window.syncHeader()
        try await Task.sleep(for: .milliseconds(350))
        let x = try await web.evaluateJavaScript("q('aside [role=separator]').getBoundingClientRect().x + 4") as? Double
        guard let x else { throw DesktopChecks.Failure(step: "missing resize edge") }
        let route = try await web.evaluateJavaScript("location.pathname") as? String
        _ = try await web.evaluateJavaScript("""
            window.attemptedSelection = false
            window.rejectSelection = () => { window.attemptedSelection = true }
            document.addEventListener('selectstart', window.rejectSelection)
            void 0
            """)
        func mouse(_ type: NSEvent.EventType, at cssX: CGFloat, clicks: Int = 1) async throws {
            let point = web.convert(NSPoint(x: cssX * web.pageZoom, y: web.bounds.midY), to: nil)
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1) else {
                throw DesktopChecks.Failure(step: "mouse event")
            }
            window.sendEvent(event)
            try await Task.sleep(for: .milliseconds(35))
        }
        try await mouse(.leftMouseDown, at: x)
        for target: CGFloat in [300, 280, 242, 225, 217, 206, 192, 185] {
            try await mouse(.leftMouseDragged, at: target)
        }
        let held = try await web.evaluateJavaScript("""
            (() => {
                const edge = q('aside [role=separator]')
                const cursor = getComputedStyle(document.elementFromPoint(185, innerHeight/2)).cursor
                return [edge.getAttribute('aria-valuenow'), String(getSelection()).length, cursor].join(' ')
            })()
            """) as? String
        print("Drag at lower limit", held ?? "unknown")
        if CommandLine.arguments.contains("--capture-resize") {
            try await DesktopChecks.capture(web, "narrow-" + (route?.contains("sessions") == true ? "sessions" : "bots"))
        }
        for target: CGFloat in [199, 228, 256, 310, 262] {
            try await mouse(.leftMouseDragged, at: target)
        }
        try await mouse(.leftMouseUp, at: 272)
        try await Task.sleep(for: .milliseconds(125))
        let ended = try await web.evaluateJavaScript("""
            (() => {
                const edge = q('aside [role=separator]')
                document.removeEventListener('selectstart', window.rejectSelection)
                return !window.attemptedSelection && String(getSelection()).length === 0 &&
                    Math.abs(Number(edge.getAttribute('aria-valuenow')) - 272) <= 2 &&
                    getComputedStyle(document.elementFromPoint(185, innerHeight/2)).cursor !== 'col-resize'
            })()
            """) as? Bool
        let after = try await web.evaluateJavaScript("location.pathname") as? String
        print("Drag released", ended == true, "same conversation", route == after)
        guard held == "220 0 col-resize", ended == true, route == after else {
            throw DesktopChecks.Failure(step: "resize past lower limit and back")
        }
        // A repeated click still toggles the sidebar after a cancelled native press.
        for expected in ["rail", "list"] {
            guard let at = try await web.evaluateJavaScript("q('aside [role=separator]').getBoundingClientRect().x + 4") as? Double else {
                throw DesktopChecks.Failure(step: "separator lost")
            }
            for clicks in 1...2 {
                try await mouse(.leftMouseDown, at: at, clicks: clicks)
                try await mouse(.leftMouseUp, at: at, clicks: clicks)
            }
            try await Task.sleep(for: .milliseconds(350))
            let mode = try await web.evaluateJavaScript("q('aside [role=separator]').closest('aside').dataset.mode") as? String
            print("Double click", expected, mode ?? "lost")
            guard mode == expected else { throw DesktopChecks.Failure(step: "double click to " + expected) }
        }
    }

    static func verify(_ web: WKWebView, sessions: Bool) async throws {
        guard let window = web.window as? ConversationWindow, let frame = web.superview,
              !web.configuration.websiteDataStore.isPersistent else { throw DesktopChecks.Failure(step: "demo window") }
        for zoom: CGFloat in [0.8, 0.9, 1, 1.1, 1.25, 1.5] {
            web.pageZoom = zoom
            window.syncHeader()
            try await Task.sleep(for: .milliseconds(190))
            let controls = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
            guard controls.count == 3, abs(web.frame.height - window.frame.height) < 1 else {
                throw DesktopChecks.Failure(step: "full content")
            }
            for kind in ["list", "rail"] {
                if kind == "rail" {
                    _ = try await web.evaluateJavaScript("q('[data-sidebar-toggle]').click(); void 0")
                    try await Task.sleep(for: .milliseconds(390))
                }
                let bounds = controls.map { $0.convert($0.bounds, to: nil) }
                let aligned = controls.indices.allSatisfy { index in
                    let rect = bounds[index], button = controls[index]
                    return abs(rect.midX - (19 + CGFloat(index) * 20)) < 1 &&
                    abs(window.frame.height - rect.midY - 22) < 1 &&
                    frame.hitTest(NSPoint(x: rect.midX, y: rect.midY)) === button
                }
                let right = bounds.map(\.maxX).max()!
                let bottom = window.frame.height - bounds.map(\.minY).min()!
                let result = try await web.callAsyncJavaScript("""
                    const header = document.querySelector('[data-mac-sidebar-header]')
                    if (header?.dataset.macSidebarHeader !== kind) return 'wrong mode'
                    const sidebar = header.closest('aside').getBoundingClientRect()
                    const buttons = [...header.querySelectorAll('button')].map(b=>b.getBoundingClientRect())
                    if (right > sidebar.right * zoom) return 'window controls outside sidebar'
                    if (!buttons.length) return 'no controls'
                    for (const b of buttons) {
                        if (b.left*zoom < right && b.top*zoom < bottom) return 'native overlap'
                        if (b.left < -0.1 || b.right > sidebar.right + 0.1 || b.width < 23.9) return 'out of bounds'
                    }
                    for (const a of buttons) for (const b of buttons) {
                        if (a!==b && Math.min(a.right,b.right) - Math.max(a.left,b.left) > 0.5 &&
                            Math.min(a.bottom,b.bottom) - Math.max(a.top,b.top) > 0.5) return 'overlap'
                    }
                    if (kind==='list' && zoom>=1 && header.offsetHeight>59) return 'extra row'
                    return 'ok'
                    """, arguments: ["kind": kind, "right": right, "bottom": bottom, "zoom": zoom], in: nil, contentWorld: .page)
                print("header", sessions ? "sessions" : "bots", zoom, kind, aligned, right, bottom, result ?? "failed")
                guard aligned, result as? String == "ok" else {
                    throw DesktopChecks.Failure(step: "window controls at \(zoom)")
                }
                if kind == "rail" {
                    _ = try await web.evaluateJavaScript("q('[data-sidebar-toggle]').click(); void 0")
                    try await Task.sleep(for: .milliseconds(320))
                }
            }
        }
    }

    /// On the same page the two sidebars must also share a user's changes,
    /// including the last expanded width while collapsed.
    static func switchModes(_ web: WKWebView) async throws {
        let outcome = try await web.callAsyncJavaScript("""
            const pause = () => new Promise(resolve => setTimeout(resolve, 420))
            const header = () => q('[data-mac-sidebar-header]')
            const width = () => header().closest('aside').getBoundingClientRect().width
            const toggle = () => q('[data-sidebar-toggle]').click()
            const first = width()
            const edge = q('aside [role=separator]')
            if (!edge) return 'missing separator'
            edge.dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowRight',bubbles:true,cancelable:true}))
            await pause()
            const expanded = width()
            if (expanded <= first) return 'not resized'
            toggle()
            await pause()
            const collapsed = width()
            if (collapsed >= expanded) return 'not collapsed'
            mode('Sessions')
            await pause()
            if (width()!==collapsed || header().dataset.macSidebarHeader!=='rail') return 'different rail'
            toggle()
            await pause()
            if (width()!==expanded) return 'session did not restore the expanded width'
            mode('Bots')
            await pause()
            if (width()!==expanded || header().dataset.macSidebarHeader!=='list') return 'different list'
            return 'ok'
            """, arguments: [:], in: nil, contentWorld: .page)
        print("Shared sidebar", outcome ?? "missing result")
        guard outcome as? String == "ok" else { throw DesktopChecks.Failure(step: "Shared sidebar") }
    }

    /// Sample the short and labelled buttons in the same WebKit window without
    /// changing the user's saved list width or zoom.
    static func newButton(_ w: WKWebView) async throws {
        guard !w.configuration.websiteDataStore.isPersistent else { throw DesktopChecks.Failure(step: "offline demo only") }
        for wide in [false, true] {
            let result = try await w.callAsyncJavaScript("""
                const button=q('aside [data-new-session]')
                const container=button.closest('header')
                container.style.width=wide?'380px':'220px'
                await new Promise(resolve=>setTimeout(resolve,220))
                const label = button.querySelector('span')
                const rect=button.getBoundingClientRect()
                const icon=button.querySelector('svg').getBoundingClientRect()
                const style=getComputedStyle(label)
                const visible=style.visibility==='visible' && style.display!=='none'
                if (wide!==visible) return 'wrong label'
                if (!visible && (Math.abs(rect.height-rect.width)>0.25 ||
                    Math.abs(rect.left+rect.width/2-icon.left-icon.width/2)>0.5)) return 'not a centered circle'
                if (visible && (label.getBoundingClientRect().right>=rect.right || rect.width<=rect.height)) return 'clipped'
                return 'ok'
                """, arguments: ["wide": wide], in: nil, contentWorld: .page)
            print("New session button", wide ? "label" : "circle", result ?? "unknown")
            guard result as? String == "ok" else { throw DesktopChecks.Failure(step: "new session button") }
        }
        _ = try await w.evaluateJavaScript("q('aside [data-new-session]').closest('header').style.removeProperty('width');void 0")
        try await Task.sleep(for: .milliseconds(200))
    }

    static func modelPanel(_ w: WKWebView, label: String, photo: String) async throws {
        guard !w.configuration.websiteDataStore.isPersistent else { throw DesktopChecks.Failure(step: "offline demo only") }
        w.window?.orderFrontRegardless()
        let result = try await w.callAsyncJavaScript("""
            const button=[...document.querySelectorAll('button')].find(b=>b.ariaLabel?.startsWith(label))
            if (!button) return 'no model trigger'
            button.click()
            for(let i=0;i<24 && !q('[role=listbox] [role=option]');i++) await new Promise(r=>setTimeout(r,80))
            await new Promise(r=>setTimeout(r,350))
            const search=q('input[aria-label="Search models"]')
            const panel=search?.closest('[role=dialog]')?.getBoundingClientRect()
            if (!panel || !q('[role=listbox] [role=option]')) return 'missing list'
            if (panel.top < -1 || panel.left < -1 || panel.bottom>innerHeight+1 || panel.right>innerWidth+1) return 'clipped menu'
            return 'ok'
            """, arguments: ["label":label], in: nil, contentWorld: .page)
        print("Model panel", label, result ?? "missing")
        guard result as? String == "ok" else { throw DesktopChecks.Failure(step: "open picker") }
        try await DesktopChecks.capture(w, photo)
        let search = try await w.callAsyncJavaScript("""
            const input=q('input[aria-label="Search models"]')
            const settle=()=>new Promise(r=>setTimeout(r,220))
            const type=v=>{Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(input,v)
              input.dispatchEvent(new Event('input',{bubbles:true}))}
            type('no-such-model-384719')
            await settle()
            if (q('[role=listbox] [role=option]')) return 'search did not filter'
            type('')
            await settle()
            if (!q('[role=listbox] [role=option]')) return 'did not reset'
            const root=input.closest('[role=dialog]')
            input.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',code:'Escape',bubbles:true,cancelable:true}))
            for(let i=0;i<10 && input.isConnected;i++) await new Promise(r=>setTimeout(r,70))
            // WebKit suspends exit animations when another app covers the
            // test window. Check Radix's state and the trigger independently.
            const trigger=[...document.querySelectorAll('button')].find(b=>b.ariaLabel?.startsWith(label))
            if (!trigger || trigger.getAttribute('aria-expanded')!=='false') return 'trigger stayed expanded'
            if (input.isConnected && !(document.hidden && root?.dataset.state==='closed')) return 'panel still open'
            return 'ok'
            """, arguments: ["label":label], in: nil, contentWorld: .page)
        print("Search, reset, escape", search ?? "failed")
        guard search as? String == "ok" else { throw DesktopChecks.Failure(step: "picker search") }
    }

    /// An unsent session has a real composer but no persisted conversation.
    static func newSession(_ w: WKWebView) async throws {
        try await DesktopChecks.capture(w, "session-empty")
        let outcome = try await w.callAsyncJavaScript("""
            const sleep = ms=>new Promise(resolve=>setTimeout(resolve,ms))
            if (!first() || !q('main button[aria-label=Attach]')) return 'missing first-message controls'
            const here=location.pathname
            fill(first(),'مسودة خاصة')
            await sleep(180)
            const dt = new DataTransfer()
            dt.items.add(new File(['synthetic'], 'demo-site.txt', {type:'text/plain'}))
            first().dispatchEvent(new DragEvent('drop',{bubbles:true,cancelable:true,dataTransfer:dt}))
            await sleep(380)
            const remove = [...document.querySelectorAll('main button')].find(b=>b.ariaLabel?.includes('Remove demo-site'))
            if (!remove) return 'missing file'
            remove.click()
            await sleep(180)
            if (remove.isConnected || first().value !== 'مسودة خاصة') return 'attachment changed text'
            if (document.querySelectorAll('main [data-slot=dictation]').length > 1) return 'duplicate dictation control'
            if(q('[data-session-row]') || location.pathname!==here) return 'premature session'
            return 'ok'
            """, arguments: [:], in: nil, contentWorld: .page)
        print("Unsent draft and file", outcome ?? "failed")
        guard outcome as? String == "ok" else { throw DesktopChecks.Failure(step: "new session draft") }
        try await DesktopChecks.capture(w, "session-start")
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { event in
            event.window === w.window ? nil : event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        w.window?.orderFrontRegardless()
        let sample = Task { @MainActor in
            try await Task.sleep(for: .milliseconds(1190))
            try await DesktopChecks.capture(w, "session-peek")
        }
        defer { sample.cancel() }
        let peek = try await w.callAsyncJavaScript("""
            const sleep=ms=>new Promise(resolve=>setTimeout(resolve,ms))
            const toggle=()=>q('aside [data-sidebar-toggle]').click()
            toggle()
            await sleep(760)
            const trigger=q('button[aria-label="Show sessions"]')
            if(!trigger) return 'no trigger'
            const left=()=>q('main').getBoundingClientRect().left
            const origin=left()
            const events=[]
            const note=e=>events.push([e.type,e.clientX,e.buttons,e.isTrusted,e.target===trigger])
            document.addEventListener('pointermove',note,true)
            const move=(node,x)=>node.dispatchEvent(new PointerEvent('pointermove',{pointerType:'mouse',buttons:0,bubbles:true,clientX:x,clientY:218}))
            move(trigger,38)
            await sleep(45)
            move(trigger,42)
            await sleep(470)
            document.removeEventListener('pointermove',note,true)
            if (!q('.sessions-peek') || left()!==origin) return JSON.stringify({picker:!!q('.sessions-peek'),origin,after:left(),input:events.slice(-8),hidden:document.hidden})
            move(q('main'),550)
            await sleep(650)
            if (q('.sessions-peek') || left()!==origin) return 'did not restore the rail'
            toggle()
            await sleep(390)
            return first()?.value==='مسودة خاصة' && !q('[data-session-row]') ? 'ok' : 'draft lost'
            """, arguments: [:], in: nil, contentWorld: .page)
        print("Sessions hover, leave, draft", peek ?? "failed")
        guard peek as? String == "ok" else { throw DesktopChecks.Failure(step: "session peek") }
        try await sample.value
    }

    /// Look at the copy *during* the animation. The original is already the correct width.
    static func send(_ w: WKWebView) async throws {
        let background = CommandLine.arguments.contains("--check-background")
        if background {
            w.window?.orderFrontRegardless()
            for _ in 0..<40 {
                if try await w.evaluateJavaScript("document.hidden") as? Bool == false { break }
                try await Task.sleep(for: .milliseconds(50))
            }
        }
        let cover = Task { @MainActor in
            guard background else { return }
            try? await Task.sleep(for: .milliseconds(1100))
            if !Task.isCancelled { try? await DesktopChecks.capture(w, "session-activity") }
            try? await Task.sleep(for: .milliseconds(1900))
            if !Task.isCancelled { w.window?.orderOut(nil) }
        }
        defer { cover.cancel() }
        let result = try await w.callAsyncJavaScript("""
            if (document.hidden) return 'background'
            const wait = ms => new Promise(resolve=>setTimeout(resolve,ms))
            const here = location.pathname
            if (!here.includes('/sessions/')) return 'left the session before sending'
            const events=[]
            const note = e=>{if(e.isTrusted)events.push(e.type)}
            const observed = ['pointerdown','keydown','popstate','wheel','visibilitychange']
            for (const name of observed) window.addEventListener(name,note,true)
            const stop=q('button[aria-label="Stop reply"]')
            if (stop) stop.click()
            for (let i=0;i<80 && q('button[aria-label="Stop reply"]');i++) await wait(50)
            if (location.pathname!==here) return 'left on stop '+events.join(',')
            const word='عاااووو'
            fill(editor(),word)
            await wait(90)
            const send=q('.composer-main[data-kind=send]')
            if (!send) return 'no send'
            let checked=null
            const observer=new MutationObserver(()=>{
              const copy = q('body > [data-message-words][aria-hidden=true]')
              if (!copy || !copy.textContent.includes(word)) return
              const row=[...document.querySelectorAll('[role=log] [data-message-words]')].find(v=>v.textContent===word)
              const range = document.createRange()
              range.selectNodeContents(copy)
              const rect=copy.getBoundingClientRect()
              const inside=Array.from(range.getClientRects()).every(line=>line.top>=rect.top-1 && line.bottom<=rect.bottom+1)
              checked = inside && row && copy.scrollHeight<=copy.clientHeight+1 && Math.abs(copy.offsetWidth-row.offsetWidth)<1 ? 'ok':'overflow'
            })
            observer.observe(document.body,{childList:true})
            send.click()
            await wait(850)
            observer.disconnect()
            if (location.pathname!==here) return 'left during reply '+events.join(',')
            const waiting = q('.session-pane .working-row')
            if (document.querySelectorAll('.session-pane [data-slot=dictation]').length > 1) return 'duplicate mic during a turn'
            const line = waiting?.closest('.activity-line')
            if (!line || getComputedStyle(waiting).direction !== 'ltr' ||
                Math.abs(waiting.getBoundingClientRect().left - line.getBoundingClientRect().left) > 3)
                return 'activity is not on the left'
            if (!checked || checked!=='ok') return checked || 'no moving bubble'
            // The scripted session streams a multi-paragraph reply. After it
            // settles, following the bottom must still be active.
            for (let i=0;i<160 && q('button[aria-label="Stop reply"]');i++) await wait(100)
            const log = q('[role=log]')
            if (!log.textContent.includes('The logs are quiet.')) return 'incomplete reply'
            // The last paragraph can still be gliding into view when the stream closes.
            const gap = () => log.scrollHeight - log.clientHeight - log.scrollTop
            if (background && !document.hidden) return 'not covered'
            // Hidden WebKit timers can tick once a second. Measure the
            // covered window directly, then sample five frames after return.
            if (background && gap() > 2) return 'covered gap '+gap()+'px'
            if (!background) {
              const deadline = performance.now() + 1800
              let settled = 0
              while (settled < 5 && performance.now() < deadline) {
                await wait(50)
                settled = gap() <= 2 ? settled + 1 : 0
              }
              if (settled < 5) return 'stalled scroll by '+gap()+'px, hidden='+document.hidden+', input='+events.slice(-8).join(',')
            }
            for (const name of observed) window.removeEventListener(name,note,true)
            return 'ok'
            """, arguments: ["background": background], in: nil, contentWorld: .page)
        print("Arabic send", result ?? "missing result")
        if background {
            // The QA app may be inactive after its only window was hidden.
            // Wait for WebKit to see the window again before measuring.
            w.window?.orderFrontRegardless()
            for _ in 0..<40 {
                if try await w.evaluateJavaScript("document.hidden") as? Bool == false { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            var visibleSamples = 0
            for _ in 0..<50 {
                try await Task.sleep(for: .milliseconds(50))
                let gap = try await w.evaluateJavaScript("(() => { const log=q('[role=log]'); return document.hidden ? -1 : log.scrollHeight - log.clientHeight - log.scrollTop })()") as? Double
                if gap == -1 {
                    // A different window may cover the test window partway
                    // through. Require five consecutive visible frames.
                    visibleSamples = 0
                    w.window?.orderFrontRegardless()
                    continue
                }
                print("Gap after return", gap ?? -1)
                guard let gap, (0...2).contains(gap) else { throw DesktopChecks.Failure(step: "scroll after uncover") }
                visibleSamples += 1
                if visibleSamples == 5 { break }
            }
            guard visibleSamples == 5 else { throw DesktopChecks.Failure(step: "window stayed covered") }
        }
        guard result as? String == "ok" else { throw DesktopChecks.Failure(step: "Arabic bubble") }
    }
}
#endif
