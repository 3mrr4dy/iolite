# Usual Bot desktop

The standalone Mac build embeds the production React client from [Web](../Web/) in one AppKit window. Swift supplies the window and Dock lifecycle, menu keyboard equivalents, Quick Message, Services, file panels, downloads, microphone prompts, login and notifications. The SwiftUI targets still build separately. Leave the local installation and the SwiftUI build with the same identifier closed while switching them.

## Paired Mac actions

On an explicitly paired Mac, **Usual Bot → Allow Mac Action Requests** controls local requests while the signed-in window is open and not minimized. The server continues its own work independently. The paired gateway needs the matching owner-only `mac-tools` plugin. Pairing is per installation. The pairing key stays out of chat, URLs and the app bundle.

Hermes can request macOS version, startup volume space, uptime or virtual memory statistics. A file or folder action opens the system picker. You can inspect a file, share up to 24 KiB of UTF-8 text, list names or summarize a folder's immediate contents. Review the task on this Mac, then review the result separately before sharing. Declining either step shares no output. Closing the window or changing conversations cancels an outstanding review. There is no general shell or write access.

`--check-status` also checks the paired connection without accepting a job. `bash Desktop/Tests/MacTaskChecks.sh --probe-utilities --probe-approval` exercises local utilities and review panels in an isolated app with no gateway.

## Build and check

Use macOS 26 with the Command Line Tools, Python 3, Node 24 or newer, and the dependencies in [Web](../Web/AGENTS.md). From the repository root, run the following.

```sh
python3 Desktop/build.py
Desktop/check.sh
```

`Desktop/check.sh --header` also checks the real window buttons against both sidebars at every supported zoom level. It sends a synthetic Arabic message in the offline demo and checks the moving bubble, the waiting line and the scroll position after streaming.

The build is ad hoc signed, sandboxed and intended for local use. It produces `build/SharedMac/dist/Usual Bot.app`. No Node service runs on the Mac for the UI. Rebuild to ship web changes. The optional Arabic typeface comes from the same private build input as the web client. Set `USUALBOT_VERSION` to the matching release number when packaging from an unversioned checkout. For a private build with an existing phone endpoint on the same relay, set `VITE_USUALBOT_PHONE_ORIGIN` to the bare HTTPS origin of its Tailscale host. This address is visible in the resulting private bundle. The QA bundle uses a different application identity. Its sign-in test is compiled out of the normal build.

Quit the running copy before launching another instance. The installed executable accepts three diagnostic options.

- `--demo` opens a nonpersistent, offline sample workspace.
- `--self-test` runs the bundled demo with synthetic chats, tests zoom, message menus, an Arabic draft and session creation, then exits. It saves two demo images to the app’s temporary folder. This mode does not register a shortcut or Services handler, request notifications or change the saved zoom.
- `--check-status` starts the normal app and reports its connection state on standard output, then exits. Only an online socket and successful roster read count as online. The check never captures the screen or prints conversation contents.

Run `Desktop/check.sh --resize` to exercise the divider in an isolated demo window at 150% zoom using AppKit mouse events. `Desktop/check.sh --background` also covers the window mid-reply and checks the last line before and after returning.

## Connection

The local deployment expects the private Usual Bot relay on http://localhost:9186 and the Hermes login service on http://localhost:9120. Both must be reachable over the owner's trusted tunnel. Keep these ports private. For a signed-out QA profile, `Desktop/check.sh --login` verifies the relay challenge, isolated Hermes password form and dismissal without submitting credentials.

The app loads the packaged index using a simulated response at the relay's URL. The page keeps its normal origin for API requests, HTTP-only cookies and WebSockets. Only the app bundle handles the usualassets scheme. JavaScript and CSS come from the signed build, with the installable website's service worker disabled. Only messages from the local main frame reach the native bridge. External links leave the app. Sign In opens the gateway in a separate web view with no native handlers, sharing only the WebKit data store. Closing that sheet releases it. A new installation may require a normal login. Existing browser cookies and the SwiftUI sign-in are separate.

## Working on the Mac

- Drag an empty part of the header to move the window. The three window controls stay fixed when you zoom, resize or collapse the sidebar. Bots and Sessions share one width and collapsed state. Drag the divider to resize, press Escape during a drag to restore the previous width, or double-click to collapse or expand. With very little space, look for Filter in More.
- Use the View menu to zoom the entire page or return to Actual Size. The level survives relaunch.
- Quick Message uses Option-Space or Control-Option-Space when available. The application menu has a switch to disable it.
- Services → Add to Usual Bot Draft adds selected text for review. Drag files into the conversation or use the attachment button.
- Choose **Chat → Add Window Picture…** or **Add Screen Area…**. Choose the source in the macOS picker. For an area, drag over the part you want. Review or remove the attachment in the message box before sending. Switching to another conversation cancels delivery to the new chat.
- In a session, choose **Continue on another device**. A configured Mac shares the private phone link. Without that setting, paste the copied code into **Search sessions** on the other signed-in device. Unsent text transfers only when draft sync is on and the draft has synced.
- Closing the window leaves the app running for Quick Message and alerts. Quit to stop it. Alerts are subject to macOS authorization and signing support. There is no closed-app push in this target.
- A renderer restart reloads the local UI. Saved data is restored through the web client's own storage and server sync. Unsent drafts still pending a save and transient state may be lost after a crash.

The SwiftUI quick panel and secondary SwiftUI windows are specific to that target. This build uses the React conversation, settings and session workspace directly. It does not migrate native-only settings or unsynced drafts.
