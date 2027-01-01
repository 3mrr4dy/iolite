# iolite for Android

A Java app around the system web view. Your server's page is the app. Setup, scanning and sign-in by code are native. The [mobile guide](../README.md) covers what both phones share.

## Signing in with a code

**Scan Code** reads what **Settings → General → Connect Phone by QR** shows in iolite. Generic builds also accept a public HTTPS name with a one-time code after you confirm the server. The two private forms are for `https://<host>.<tailnet>.ts.net` without a port:

| Code | What happens |
| --- | --- |
| `<origin>/#iolite-pair=<43 characters of A–Z a–z 0–9 _ ->` | The app signs in with the single-use code, then opens the page |
| `<origin>` | The app opens the server's own sign-in page |

- `SetupCode` separates the code from the address. `PairClient` sends it once as `{"code":"…"}` to `POST /auth/iolite/pair`, with no redirects and no second try. It's in no address, saved preference, log, clipboard or page.
- The server answers `200` with `{"ok":true}` and its usual sign-in cookies. They go straight into the web view's cookie store. A cookie with a `Domain` is refused, and `Secure` and `HttpOnly` are added when missing.
- `401` means the code expired or was used, `429` too many tries. `404` and `405` mean the server is too old for codes, so the app offers its sign-in page.
- A link that holds a code opens nowhere from the page.
- Scan inside the app. The phone's own camera opens codes in the browser, because an app can't claim every private server's address.

## A server without Tailscale

Build with `-PiolitePairHost=iolite.example.com`, or set `IOLITE_PAIR_HOST`, to also take sign-in codes for that one public server. It's a lowercase host name alone: the build stops at an address, port, path, wildcard, IP address or `.ts.net` name. It's empty by default, and Tailscale servers work either way.

Scanning is the only way to sign in there. The app never shows that server's `/login` or `/auth/` pages. When a sign-in ends, the old page closes. Reconnecting to the network or restarting the app leaves Scan Code on screen until a new sign-in succeeds. If the saved private server stops answering, you can also scan directly from the connection error. Switching servers removes local drafts and offline chats after you confirm the change and the server accepts the code. A phone that can't scan can't use that server.

## Building on GitHub

[The Android workflow](../../.github/workflows/mobile-android.yml) tests and builds every change. To build for one public server:

```sh
gh workflow run mobile-android.yml --ref <branch> -f pair_host=iolite.example.com
```

- It fails unless both APKs were compiled for exactly that host, or for none when it's left out. `scripts/verify-apk.mjs` reads it from the compiled app, and checks that no signing key is inside.
- The log hides the host. The APKs hold it, and anyone signed in to GitHub can download a public repository's artifacts for the 7 days they're kept.
- No signing key is used. Sign `app-release-unsigned.apk` yourself, with the installed app's key, then check it with `apksigner verify --print-certs`. `app-debug.apk` has a throwaway key from that run, so it can't update another install.

## Google's code scanner

Scanning uses `play-services-code-scanner`, so the app needs no camera permission. Google says codes are read on the phone and never sent to its servers. Its library does [send usage data](https://developers.google.com/ml-kit/android-data-disclosure), such as the phone's model, the app's package name, speed and errors. Google asks apps to tell people so.

A phone without Google Play services can't scan. **Enter Address Instead** and the server's sign-in page work there, for a server on Tailscale.

## Updating an installed app

The package stays `dev.usualbot.mobile` and so do the saved address and the page's storage. An update must be signed with the same key as the installed app, or Android refuses it.

## Checks

```sh
node --test Mobile/android/tests/*.test.mjs   # from the repository root, no Android SDK
cd Mobile/android && gradle :app:testDebugUnitTest :app:lintDebug :app:assembleDebug
```

The [mobile guide](../README.md#build-for-android) lists what the second needs.
