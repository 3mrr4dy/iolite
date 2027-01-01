# Run iolite

Use the **macOS** bundle for the Mac app plus the server, or the **Server** bundle for a browser on Linux, Windows or macOS. Each installation runs its own Hermes, iolite web client and sign-in service. The first start downloads the pinned Hermes image and builds the clients. Keep Docker running.

## First start

1. Install Docker with Docker Compose v2. On a Mac or Windows, start Docker Desktop with Linux containers. The engine uses an amd64 image. Arm hosts need x86 emulation.
2. Extract the entire archive. On a Mac use **Start iolite.command**. On Windows use **Start iolite.cmd**. On Linux run `sh start` in the extracted folder. Allow several minutes on first start.
3. Choose a password in the terminal. Open [iolite on this computer](http://localhost:9186) and sign in as **owner**. This creates the connection automatically. Keep the URL exactly as shown. The loopback port accepts the localhost hostname.
4. Open model settings and connect your own provider before your first chat. You can also run `docker compose exec -u 10000 gateway hermes model` and restart the gateway. Inference can incur charges with your provider.

You can run the server alone and use the browser. The Mac app requires Apple Silicon and macOS 26 or later. This preview has an ad hoc signature. macOS may block it on first launch. If your Mac requires a notarized build, use the web client. Keep the entire folder for future starts.

## Optional Mac control

First open the Mac app and sign in. Run **Pair Mac.command** from the same folder, review its prompt and reopen iolite. In Settings review Mac Access and Computer Use. macOS may separately request Accessibility and Screen Recording. Pairing is local to this installation and computer. Treat access to Docker on this host as administrator access.

## Optional phone access

The host needs an HTTPS DNS name reachable from the phone. Only use a server and TLS proxy you control.

1. In the extracted folder create a plain text file named `.env` containing one line, for example `IOLITE_HOST=chat.example.org`. Use your own lowercase public name. Run `docker compose --profile mobile down` first if already running, then use the starter again.
2. Point your HTTPS reverse proxy at `http://127.0.0.1:9188` on the same host. Preserve the original Host header, set X-Forwarded-Proto to https, and pass WebSocket upgrades. Only expose the code-only endpoint on 9188 through TLS. Keep ports 9186 and 9120 private.
3. On the computer open **Settings → General → Connect Phone by QR** in the signed-in web client. Open **Scan Code** in iolite on your phone and check the server name before accepting. On the Mac, launch again with **Start iolite.command** after first opening the app to load the configured public name.
4. Each code expires after two minutes and works once. A second computer can use the separate browser sign-in code.

Android 11 or later installs the signed APK. The iPhone app needs iOS 26 or later and Apple signing. The unsigned IPA is for people with a signing workflow. For Xcode, open Mobile/ios/UsualBotMobile.xcodeproj from the full source release and set your team and bundle identifier.

## Data and updates

The Compose project defaults to `iolite`. Keep the same project name when upgrading. Docker volumes named engine and sessions hold the Hermes profile, sign-in data and conversations. Back them up before upgrades. Keep your password and signing material out of the installation archive.

Run `docker compose --profile mobile down` to stop. The volumes remain. Avoid the volume deletion option. To upgrade, stop the old copy, extract the new one separately, copy only your own .env if you set a public name, and start again. Locally modified bundled plugins may be replaced. If startup fails, check `docker compose ps` and `docker compose logs gateway` locally. Logs can contain private information.

This is a single-owner preview. No customer data, model subscription, WhatsApp number or custom business agent is supplied. Each integration needs its own account. The Mac app uses the local API and does not install a tunnel or register a public DNS name.

The gateway image uses [Hermes Agent](https://github.com/NousResearch/hermes-agent) v1.1.0. Source notices are in LICENSE, UPSTREAM.md and the bundled components.
