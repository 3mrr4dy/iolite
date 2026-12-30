# iolite mobile

The iPhone app uses UIKit, SwiftUI and the local HermesKit and UsualUI packages. It connects to a private deployment of [iolite](../docs/guides/web.md). Its inbox, sessions, conversations, attachments, model controls and settings run on the phone. UI updates require an app update.

The Android app uses Java and the system WebView. Its conversation UI comes from the server. Neither app bundles credentials or a server address.

## Connecting

The server must be reachable from the phone over HTTPS, normally through the Tailscale app. On first start, enter its address. `https://<host>.<tailnet>.ts.net` is accepted as is. Any other https name asks you to confirm that you run it. Plain http, IP addresses, one-word names, and anything with a path, sign-in or query are refused. The address is stored on the phone and is never part of the build.

### iPhone

Use a server with one authenticated iolite gateway, Hermes password sign-in, cookie-based session checks, and the Hermes single-use WebSocket ticket endpoint on the same HTTPS origin. The phone can read its local cache while it checks the account and gateway. It only displays conversations and restores drafts after confirming the signed-in account. Messages use the Hermes socket. The gateway HTTP relay handles API requests including attachments. A server offering only an HTML login page cannot serve this client.

When updating the earlier iPhone app in place, the app looks once for a matching secure WebKit sign-in cookie. Sign in again if that session has expired. Conversations saved on the server stay there. Finish or copy unsent web drafts before updating. The new app keeps its own drafts and offline cache per server and account.

Touch and hold the app icon for **New Session**, **Bots**, **Reload** or **Server Address**. Switching servers signs out of the active account and removes that account’s local drafts and cache.

### Android

Sign-in happens in the server page. The web view keeps cookies for that server. Authentication flows that need to navigate the main page to another host are unsupported.

- The main page can only be the saved origin. `http`, `https`, `mailto` and `tel` links open outside the app. Every other scheme is refused.
- There is no JavaScript interface to native code. On Android, `assets/save.js` runs in the saved server's page to pass one file at a time through a message port, because Android WebView can't download `blob:` addresses. It can't call the app.
- Certificate errors can't be bypassed.
- Files use the system pickers. The microphone is allowed only for the saved server, after the system asks. Photos on Android go through the phone's camera app.

## Build for iPhone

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
