# iolite desktop

The standalone Mac build embeds the production React client from [Web](../Web/) in one AppKit window. Swift supplies the window and Dock lifecycle, menu keyboard equivalents, Quick Message, Services, file panels, downloads, microphone prompts, login and notifications. The SwiftUI targets still build separately. Leave the local installation and the SwiftUI build with the same identifier closed while switching them.

## Paired Mac actions

Open **iolite → Settings… → Mac access** to see the connection and control what the paired Hermes owner can do. **Let Bots use this Mac** on that page turns the connection off or on. Requests require a signed-in window that is open and not minimized. Switching chats or closing the window cancels pending work. Server work is independent. The private gateway needs the matching owner-only `mac-tools` plugin. The pairing key stays out of chat, URLs and the app bundle.

Choose **Project folder** or **Mac account** under **Access**. Set **Default permission** to control when iolite asks before running a request.

- **Project folder** is the initial scope. It uses the project you choose and a sandboxed command helper with no network. By default, writes, commands and app actions require review even when the device default allows reads.
- **Mac account** uses your normal macOS user. Choose **Always Allow** to approve account actions without further prompts, or **Ask Every Time** to review them on this Mac. The account choice is stored locally for this pairing. Project rules never grant account access. Switching back to **Project folder** cancels the current request, removes the account grant and restores the previous project settings.

Open **Advanced** to review results, override individual categories or remove saved decisions. **Never allow** at the device level blocks every action in the current scope, including saved exceptions. **Reset Mac access** revokes account access and forgets the project and its rules. These settings are local to the Mac. A remote request cannot change them.

Allowed actions share their results with the requesting chat automatically, including file contents. Enable **Review results even for allowed actions** to inspect them first. Keeping a result private doesn't undo an action. A cancelled write or launch may have completed. Check the file or app before repeating it.

### Mac account

The embedded `MacUserCommands.xpc` service runs outside the project sandbox as your signed-in user. It accepts calls from the signed app that contains it. Commands can access the network, read, change or remove personal files, and use tools and accounts configured on the Mac. A file-tool restriction does not limit what an allowed command can do. Ordinary file permissions and macOS privacy prompts still apply.

- `mac_run` accepts a program name or absolute executable path, a list of arguments and an optional absolute `cwd`. Shell syntax requires an explicit shell such as `zsh -c`. Commands start in your home directory unless a working directory is supplied. The environment includes standard developer tool directories and the login SSH agent when available. It does not import an open Terminal session or handle interactive password prompts.
- `mac_read`, `mac_list`, `mac_search` and `mac_write` accept absolute paths. Relative paths start at your home directory. File tools skip suspected credentials and bound response sizes. Use an absolute path for individual dotfiles such as a project's `.gitignore`.
- Account commands do not receive administrator privileges. **Stop** targets the running process group. An explicitly detached process can continue after the command finishes.

### Computer Use

In **Settings → Mac access → Mac account**, choose **Off**, **Foreground** or **Background**. Existing profiles start in Foreground. Off blocks app launches, activation and window tools. Commands and file access have separate rules. Switching modes cancels any current Mac request.

Background targets one running instance of the requested app. Opening an app asks macOS to launch without activation. Supported actions include inspecting, pressing a control, filling a field, typing into an editable selection, and reading or capturing a window. A coordinate click needs one matching accessible control. When a gesture, key or other input needs focus, a native card on the paired Mac asks before bringing the app forward. Choose **Allow Once** for this operation, **Allow for Task** for the current request across apps, or **Always Allow** for this app on this pairing. Under **Mac access → Saved decisions**, remove the foreground decision to be asked again. Explicit activation also uses this card. Other requests still start in the background. The original window is rechecked before input and no uncertain action is replayed. An app can still display its own dialog. While minimized, iolite can only handle otherwise pre-approved app and window operations. The foreground card can still appear.

Use `mac_app` with an exact `app_name` or `bundle_id`. If multiple installed apps share a name, only a single running match at the exact installed path takes priority. Otherwise use its bundle ID. Setting `inspect_after` on open, activate, press, set_text or click requests a separately authorized inspection. For graphics without accessible labels, `mac_window read_screen` uses the last inspected window reference to recognize text locally and return approximate coordinates. It requires the macOS capture and Accessibility permissions. A screenshot is a separate operation.

For a known, reversible sequence of 2–12 buttons on one panel, pass `buttons` to `mac_app open` or use `mac_window press_sequence` with the inspected window reference. The Mac authorizes both inspection and pressing, validates the labels in advance and checks the window between presses. Read the final inspection. `completed` counts accepted presses and `unchanged_steps` lists one-based positions without a visible change. Never blindly replay a partial sequence. Use `focus` to narrow a long inspection to a literal label and nearby lines.

`["inspect", bundle, focus]` applies the focus on the Mac, before the 16 KB limit, so a match far down a long page is still found. The focus is a literal phrase of 1 to 96 Unicode scalars without control characters or anything that looks like a credential. Case and accents don't matter. After the `App:` and `Window [win_…]` lines come the matching lines, what contains them and the nearest controls, with their `ax_` references. `…` marks a gap. Matching lines also show their help and description after `also`, and a switch shows `(checked)`, `(not checked)` or `(mixed)`. The last line always starts with `[Focus:` and says one of these:

- `[Focus: 2 matches. Other lines were left out.]`
- `[Focus: 5 of 40 matches fit. Use a longer phrase for the rest.]`
- `[Focus: no matches.]`

If the window has more elements than one reading covers, the line ends with `Part of the window couldn’t be read.]`, so no matches is then not conclusive. A focused reading follows the same permission and saved decision as `inspect`. Private controls are left out before anything is matched.

A browser's own toolbar keeps its `ax_` references while an `http` or `https` page changes its content. They end when the page's address, the window, the toolbar, or the control's role, label, help, value or state changes, or when the window's title changes in more than its numbers. Controls in the page still need the whole reading, and so do toolbars in other apps, where a button may act on what is selected.

### Projects and applications

- Choose a trusted project in Mac access. The picker can remember it across launches. Forgetting it or selecting a different folder clears project rules and command decisions. Keep home, system and hidden folders outside the project.
- `mac_list`, `mac_search` and `mac_read` work with relative paths. Use `.` for the whole project when listing or searching. Reads return up to 24 KiB including the file digest. Hidden files, links and suspected credentials are skipped or refused. Search is bounded and skips dependency directories unless explicitly targeted.
- `mac_write` saves up to 16 KiB of text. Use `new` to create a file or the sha256 from a recent read to replace it. The parent folder must exist. Replacements require a volume supporting atomic exchanges.
- `mac_window` works in Mac account mode. Under **Advanced → Control app windows**, choose Ask, Allow or Block separately from command permissions. Mac access shows the macOS permissions for window control and screenshots above Advanced. Foreground mode requires the named app in front. Inspect returns accessible text and control references, press and set_text use one current reference. After a change inspect again. Saved decisions cover an operation and an app, never field contents. Secure fields and protected apps are excluded. For a screenshot of the current window, pass `front` as the reference. An inspected `win_` reference still requires the same window. With Screen Recording alone, a single unambiguous window can be previewed and shared manually.
- `mac_app` can check, launch or bring forward a named app in an Applications folder. Saving a decision for a status check does not authorize launch. Remove saved rules in Mac access. This permission does not provide window contents, keystrokes or clicks.
- `request_mac_action` still supports macOS version, disk space, uptime and virtual memory. The older one-off file and folder requests use a picker and preview every time.

### Commands

Use `mac_run` with a tool name and literal arguments. Review the resolved tool, arguments, project and timeout on this Mac. Choose once, always or never, then **Apply**. A saved decision matches the same project, executable path, arguments and timeout. Project scripts can change between runs. Clear command decisions from Mac access.

While a command runs you can still type and scroll. Use **Stop command** in the activity line or **Stop Mac Command** in the Chat or menu bar menu to end it. The timer shows total reply time. The timeout defaults to 120 seconds and can reach 300. Closing the app also ends it. Long output keeps its start and end, up to 24 KiB. Lines that look like credentials are hidden, but this can't recognize every secret.

In **Project folder** mode a command can read, change or delete anything in the chosen folder, including ignored files such as `.env`. It runs in `MacCommands.xpc`, a separate App Sandbox with no network access and no access to the app's sign-in, pairing key or cache. It gets a temporary home folder and a fixed set of environment variables. Homebrew's tools are readable, but not its settings or data.

The following limits apply in project mode.

- Installing packages, `git push` and anything else that needs a network or your saved credentials fails.
- macOS won't run programs stored in the chosen folder. `clang` and `swiftc` can build a program but not start it. `swift build`, `swift test` and JavaScript tools with a native program in `node_modules` fail. Run a script through its interpreter, for example `sh build.sh`.
- Only a tool name is accepted. Inline shell text such as `sh -c`, and tools such as `sudo`, `open` and `osascript`, are refused before review.
- A program that deliberately detaches from its command can keep running after it, still inside the sandbox.

`--check-status` also checks the paired connection without accepting a job. `bash Desktop/Tests/MacTaskChecks.sh --probe-utilities --probe-approval` runs commands in the signed helper, local utilities and review panels in an isolated app with no gateway. Run `bash Desktop/Tests/MacUserCommandChecks.sh` for account execution, caller verification, cancellation, local networking and SSH configuration. Run `bash Desktop/Tests/MacApplicationsChecks.sh` to check launching and switching between disposable fixture apps.

## Build and check

Use macOS 26 with the Command Line Tools, Python 3, Node 24 or newer, and the dependencies in [Web](../Web/AGENTS.md). From the repository root, run the following.

```sh
python3 Desktop/build.py
Desktop/check.sh
```

`Desktop/check.sh --header` also checks the real window buttons against both sidebars at every supported zoom level. It sends a synthetic Arabic message in the offline demo and checks the moving bubble, the waiting line and the scroll position after streaming.

For repeated installations, set `IOLITE_MAC_SIGNING_IDENTITY` to an existing Apple Development signing identity before running the build. Alternatively, a local development identity already in Keychain can be selected by saving its public DER certificate as `~/Library/Application Support/iolite/Signing/iolite-local.cer`. The app and both helpers use that identity. The build never installs a certificate or changes trust settings. Once installed with a certificate, updates must satisfy the previous signing requirements for all three components. Without one, the default ad hoc signature changes with the code and macOS may ask for access again. Check both permissions in **Settings → Mac access** from the installed app launched through Finder.

The build is sandboxed and intended for local use. It produces `build/SharedMac/dist/iolite.app`. No Node service runs on the Mac for the UI. Rebuild to ship web changes. The optional Arabic typeface comes from the same private build input as the web client. Set `USUALBOT_VERSION` to the matching release number when packaging from an unversioned checkout. For a private build with an existing phone endpoint on the same relay, set `VITE_USUALBOT_PHONE_ORIGIN` to the bare HTTPS origin of its Tailscale host. This address is visible in the resulting private bundle. The QA bundle uses a different application identity. Its sign-in test is compiled out of the normal build.

To update an existing installation, run `python3 Desktop/install.py CURRENT_CF_BUNDLE_VERSION` with the installed build number. The installer checks the signature and bundle ID, saves the previous app in `build/SharedMac/`, and migrates an older `Usual Bot.app` to `iolite.app`. Both names use the same data container. If both already exist, the installer stops before making changes.

Quit the running copy before launching another instance. The installed executable accepts three diagnostic options.

- `--demo` opens a nonpersistent, offline sample workspace.
- `--self-test` runs the bundled demo with synthetic chats, tests zoom, message menus, an Arabic draft and session creation, then exits. It saves two demo images to the app’s temporary folder. This mode does not register a shortcut or Services handler, request notifications or change the saved zoom.
- `--check-status` starts the normal app and reports its connection state on standard output, then exits. Only an online socket and successful roster read count as online. The check never captures the screen or prints conversation contents.

Run `Desktop/check.sh --settings` to test the menu, Mac access rules, Quick Message switch and phone QR in an isolated demo. The demo keeps decisions in memory and never starts a Mac request. Run `Desktop/check.sh --resize` to exercise the divider in an isolated demo window at 150% zoom using AppKit mouse events. `Desktop/check.sh --background` also covers the window mid-reply and checks the last line before and after returning.

## Connection

The private deployment serves the app and its isolated sign-in form at http://localhost:9186 over the owner’s SSH tunnel. The server verifies the Hermes session. Keep the ports private. For a signed-out QA profile, `Desktop/check.sh --login` verifies the relay challenge, isolated Hermes password form and dismissal without submitting credentials.

The app loads the packaged index using a simulated response at the relay's URL. The page keeps its normal origin for API requests, HTTP-only cookies and WebSockets. Only the app bundle handles the usualassets scheme. JavaScript and CSS come from the signed build, with the installable website's service worker disabled. Only messages from the local main frame reach the native bridge. External links leave the app. Sign In opens the relay’s /login form in a separate web view with no native handlers, sharing only the WebKit data store. Closing that sheet releases it. A new installation may require a normal login. Existing browser cookies and the SwiftUI sign-in are separate.

## Working on the Mac

- Press **⌘,** for Settings. **Gateway → Hermes sign-in** opens the isolated sign-in form. The signed-out view also offers sign-in directly.
- Choose **Settings → General → Connect Phone by QR…** or use the menu bar item. On a phone connected to the same Tailscale network as your server, open iolite and tap **Scan Code**. The code signs the phone in, works once and lasts two minutes; closing the dialog cancels it. With an older server it holds only the web address, and you sign in on the phone. The Mac can be offline once the phone is connected.

- Drag an empty part of the header to move the window. The three window controls stay fixed when you zoom, resize or collapse the sidebar. Bots and Sessions share one width and collapsed state. Drag the divider to resize, press Escape during a drag to restore the previous width, or double-click to collapse or expand. With very little space, look for Filter in More.
- Use the View menu to zoom the entire page or return to Actual Size. The level survives relaunch.
- Quick Message uses Option-Space or Control-Option-Space when available. Use **Settings → General → Quick Message** to see or change its availability.
- Services → Add to iolite Draft adds selected text for review. Drag files into the conversation or use the attachment button.
- Choose **Chat → Add Window Picture…** or **Add Screen Area…**. Choose the source in the macOS picker. For an area, drag over the part you want. Review or remove the attachment in the message box before sending. Switching to another conversation cancels delivery to the new chat.
- In a session, choose **Continue on another device**. A configured Mac shares the private phone link. Without that setting, paste the copied code into **Search sessions** on the other signed-in device. Unsent text transfers only when draft sync is on and the draft has synced.
- Closing the window leaves the app running for Quick Message and alerts. Quit to stop it. Alerts are subject to macOS authorization and signing support. There is no closed-app push in this target.
- A renderer restart reloads the local UI. Saved data is restored through the web client's own storage and server sync. Unsent drafts still pending a save and transient state may be lost after a crash.

The SwiftUI quick panel and secondary SwiftUI windows are specific to that target. This build uses the React conversation, settings and session workspace directly. It does not migrate native-only settings or unsynced drafts.
