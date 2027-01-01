# iolite mobile

For the public packages, see [Run iolite](../Server/README.md). The generic QR scanner accepts a new HTTPS server only with a pairing code and confirmation. Host-specific builds keep their configured host restrictions.

The iPhone app uses UIKit, SwiftUI and the local HermesKit and UsualUI packages. It connects to a private deployment of [iolite](../docs/guides/web.md). Its inbox, sessions, conversations, attachments, model controls and settings run on the phone. UI updates require an app update.

The Android app uses Java and the system WebView. Its conversation UI comes from the server. Neither app bundles credentials. A build can pin one public hostname for code-only sign-in.

## Connecting

For a build configured with a public server, follow [Link a device](../docs/guides/web.md#open-your-private-workspace-on-another-device).
Open iolite and scan the sign-in code from a signed-in Mac or browser. A network connection
to that server is enough. The app checks the exact hostname before sending a code.

Private deployments can still use a Tailscale HTTPS address. If your deployment supports
manual setup, enter only its HTTPS origin. The app saves the selected server on the phone.

### iPhone

On a supported iPhone, choose **Scan Code** and point it at **Settings → General → Connect Phone by QR** in iolite. The code signs the phone in, with no password. **Enter Address Instead** is for servers without codes, other HTTPS hosts, or a phone without a camera.

The code is `https://<host>.<tailnet>.ts.net/#iolite-pair=<43 characters>` and works once. The app splits it in memory and sends the characters in the body of one `POST /auth/iolite/pair` to that origin, without cookies or redirects. It never stores, shows or logs them. The sign-in already on the phone is replaced only after the server accepts the code, so an expired one changes nothing. Scanning the server the phone already uses keeps its drafts and offline chats; another server asks first, before the code is spent. The sign-in it replaces is ended on the server too. Signing out, or changing server, removes the sign-in from the iPhone at once, then ends that one sign-in with `POST /auth/logout`; your other devices stay signed in. If the server can’t be reached, the app says so and offers to try again. Closing the app signs nothing out. A code that holds only the address still works, and that server then asks for the password.

Use a server with one authenticated iolite gateway, Hermes password sign-in, cookie-based session checks, and the Hermes single-use WebSocket ticket endpoint on the same HTTPS origin. The phone reads the signed-in identity and the gateway list before loading its own local data. Messages use the Hermes socket. The gateway HTTP relay handles API requests including attachments. A server offering only an HTML login page cannot serve this client.

When updating the earlier iPhone app in place, the app looks once for a matching secure WebKit sign-in cookie. Sign in again if that session has expired. Conversations saved on the server stay there. Finish or copy unsent web drafts before updating. The new app keeps its own drafts and offline cache per server and account.

Touch and hold the app icon for **New Session**, **Bots**, **Reload** or **Server Address**. Changing servers ends the current sign-in. Unsent work for a confirmed account stays on this phone, specific to that server, provider, user and gateway. **Sign Out** clears drafts and offline chats for every account at that server, even while disconnected. Use it before giving the phone to someone else.

For an address change on the same deployment, a private `device-local` build may set `IOLITE_DRAFT_MOVE` alongside `IOLITE_PAIR_HOST`. Only set it after verifying that both origins serve the same account database and single gateway. Its value is the lowercase SHA-256 hex digest of the UTF-8 private HTTPS origin, public HTTPS origin and gateway ID, separated by single line feeds, with no trailing newline. Scanning a code for that public host allows the new authenticated account to recover its own local drafts file once. The previous address must be a tailnet address. No chat history, passwords or cookies move. A pending send waits for review. A conflict keeps both files in place and shows a notice. Standard builds have no such mapping.

If the server ends the sign-in, the phone keeps drafts, unsent messages and offline chats, out of sight, for the same account on the same server and gateway (`provider` and `user_id` from `GET /api/auth/me`). Another account never sees them. A message that was waiting is then “Not sent” until you choose Retry, as the server may already have it. If the server doesn’t name the provider, nothing is kept. Files you hadn’t sent yet aren’t kept.

The Inbox keeps unfinished replies on this device with the drafts for each Bot and result. If a reply was interrupted, open the result again or use **Check Again**. The app looks for the original submission ID. It never retries by itself. **Put Back in Message** lets you review the text and send it with the same ID. Changing the words starts a new reply.

Where the gateway has the `whatsapp-desk` plugin on, the WhatsApp Bot (profile `whatsapp`) has **WhatsApp Status** in its chat's **…** menu and its profile. It shows counts and times only, and reads them on opening and on **Refresh**, never by itself: the plugin answers ten reads a minute for all devices together.

#### One public server, without a VPN

A build can name one server on the open internet: `IOLITE_PAIR_HOST=chat.example.com bash Mobile/ios/ci.sh device-local`, or `IOLITE_PAIR_HOST = chat.example.com` in `Signing.local.xcconfig`. It is a lowercase DNS name alone, compared exactly: no scheme, port, path, wildcard or IP address. It's empty by default, and only `device-local` reads it.

That server's codes look and work the same as private ones, which still work too. It takes nothing else: the app never sends it a password, and an expired sign-in asks for a new code. Anything in front of the server must let the app's requests through without a page of its own, such as a Cloudflare Access login or a browser challenge.

### Android

For a QR sign-in, the native app exchanges the code over HTTPS and installs the resulting cookies in the WebView. A private server can also show its sign-in page. Authentication flows that need to navigate the main page to another host are unsupported.

- The main page can only be the saved origin. `http`, `https`, `mailto` and `tel` links open outside the app. Every other scheme is refused.
- There is no JavaScript interface to native code. On Android, `assets/save.js` runs in the saved server's page to pass one file at a time through a message port, because Android WebView can't download `blob:` addresses. It can't call the app.
- Certificate errors can't be bypassed.
- Files use the system pickers. The microphone is allowed only for the saved server, after the system asks. Photos on Android go through the phone's camera app.

## Build for iPhone

For navigation changes, [prepare the private Cloud preview](CloudPreview/README.md). To package
the current checkout for a device without starting a simulator, run `bash Mobile/ios/ci.sh device-local`
on macOS. It reuses `build/LocalPhone`, runs at utility priority with one build job, and writes
`build/ios-device-local/UsualBot-unsigned.ipa`. Sign it before installation.

Use Xcode 26 or later and an iPhone running iOS 26 or later. For a device, create `ios/Signing.local.xcconfig` as [Signing.xcconfig](ios/Signing.xcconfig) describes. From the repository root:

```sh
xcodebuild -project Mobile/ios/UsualBotMobile.xcodeproj -scheme UsualBotMobile \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/MobileIOS CODE_SIGNING_ALLOWED=NO build
```

To install, open the project in Xcode, pick your iPhone and press **Run**. For a personal development signing identity, check the provisioning profile expiry. Re-sign before it expires.

## Build for Android

You need JDK 17, Gradle 8.13, and an Android SDK with `platforms;android-36` and `build-tools;35.0.0`. Set `ANDROID_HOME`. The first build downloads the Android Gradle Plugin and JUnit. There is no Gradle wrapper in the repository.

```sh
cd Mobile/android
gradle :app:testDebugUnitTest :app:lintDebug :app:assembleDebug
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

The debug APK is signed with that computer's debug key, which is enough for your own phone. Keep the key: an APK signed with another one can't update the app in place. `assembleRelease` makes an unsigned APK. The app needs Android 11.

## Check without the mobile SDKs

```sh
Mobile/ios/check.sh
node --test Mobile/android/tests/save.test.mjs
```

`check.sh` runs the address and link rules in [shared/rules.tsv](shared/rules.tsv), then checks project links, parses the iPhone shell and type-checks the setup UI against Mac Catalyst. The iPhone workflow builds the release IPA and captures setup, the sidebar, the model picker and demo conversations in a debug simulator build. The Arabic demo checks short messages and mixed-direction text on iOS itself. The IPA must be signed before installation. Android's unit test runs the same rules.

## Limits

- A cold start requires a connection to verify the account. If your server uses Tailscale, connect Tailscale first.
- The server sets sign-in lifetimes. A session cookie may expire between launches.
- The standalone builds do not register for APNs or FCM. Background notifications while the app is closed require additional signing and server configuration.
- The app can't claim arbitrary private server domains. Links opened outside the app may go to the browser.

## Opening a chat

On iPhone a valid saved login lets the app check the account and workspace together. Only the
account check can renew sign-in during that parallel read. The app waits for both checks before
opening the account's cache. It reads the last session's Bot first and leaves a new draft open
if you have started writing.

The simulator workflow records memory and launch time up to the relevant ready marker. Each chat
also starts once on a clean install. Select **stress** for seven rounds in a manual workflow run.
A failed launch or timeout fails the job.

For **OpenBot** and **OpenSession**, look for `selection_to_frame_ms` in the workflow log.
It measures from choosing the chat on Home until the first populated transcript frame is committed.
This excludes application startup, the demo pause and fetching the list. It uses local demo data
on a hosted Debug simulator. Use a physical device to assess real network and touch latency.

The same log records time to the first chat body and the populated transcript, all relative
to selection. The profile must stay unbuilt until the chat frame commits. The demo then invokes
the header action and captures the profile for both a Bot and a session.
