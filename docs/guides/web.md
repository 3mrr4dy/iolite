<a href="../../README.md"><img src="../../Web/public/icon-192.png" alt="" width="24" height="24" align="absmiddle"> iolite</a> / <a href="getting-started.md">Getting started</a>

# iolite for the web

iolite for the web is the same iolite, in a browser: for Windows, Linux, Android, a computer
that isn't yours, or anyone who'd rather not install an app. It has the Mac app's features and
talks to the same Hermes gateway, so your chats, rooms and routines are the same everywhere.

There's no iolite website to sign in to. You run it yourself, next to your gateway or anywhere
that can reach it, from a Docker image you build from this repository. There's no published iolite
image: `ghcr.io/usual-labs/usual-bot-web` is [the original Usual Bot](#run-the-original-usual-bot).

## Open your private workspace on another device

On a Mac or browser that already has access, choose **Settings → General → Connect Phone by QR**.
Open iolite on your iPhone or Android device, tap **Scan Code** and point it at the QR.
Leave the first screen open until it confirms the connection. A phone with a build for your
public HTTPS host can do this over cellular data. With a private tailnet address, connect
Tailscale first.

To use a second browser, choose **Sign In on Another Computer** in the same dialog.
Open the exact HTTPS address it shows and enter the three groups of four characters.
Only use a browser you trust. A code works once for two minutes. Closing the dialog cancels
it. Switching between phone and browser cancels the previous code. A phone code belongs
in the scanner inside the app. Never send a screenshot of it to another person.

If you see a code with just a server address, your private deployment may be running an
older sign-in service. Address-only setup requires a separate login. A phone configured
for code-only access to a public host requires a fresh sign-in code.

### Configure one origin across devices

The server operator supplies the authenticated gateway. A build setting alone cannot make
an iolite server reachable. Use the same host for the client builds and the code issuer.

| Client | Example build input |
| --- | --- |
| Web and Mac | `VITE_USUALBOT_PHONE_ORIGIN=https://chat.example.com` |
| iPhone device build | `IOLITE_PAIR_HOST=chat.example.com bash Mobile/ios/ci.sh device-local` |
| Android | `IOLITE_PAIR_HOST=chat.example.com` in Gradle's environment or `pair_host` in the Android workflow |

A hostname is visible in a compiled client. Keep passwords, signing keys and tunnel
credentials off the build machine's command line and out of the repository.

For a code-only deployment, protect the entire relay, including its sockets, with a
session check. Only an authenticated device can issue, check or cancel a code.
The browser login page and native app redeem their own codes at `POST /auth/iolite/pair`.
The response sets fresh host-only cookies. Keep password and gateway setup routes off
the public origin. `Web/private/login.html` is for a separate private password listener.
The generic web image does not install the authentication gateway.

## Writing in Arabic

Type in Arabic or English in the same chat. The composer follows your words, and each
paragraph of a reply can start on its own side. A list keeps its markers together and a
table follows its headings. Code, phone numbers and links keep their reading order.
Switching languages leaves the controls in place and the text you copy unchanged.

The default build uses your device's fonts. To use WhatsApp Sans for Arabic in a private
build, supply a licensed copy of `whatsapp-sans.woff2` in `Web/src/theme/fonts/` before
building the web client. For the Apple apps, put it in
`Packages/UsualUI/Sources/UsualUI/Resources/`. The font file stays out of Git but is
included in the resulting build. Only share a build if you have distribution rights.

## How replies appear

In a Bot chat the Bot's picture moves while it works. **Typing…** appears as it writes.
Each finished message arrives in one bubble. For a live preview, turn on **Settings →
General → Chat → Show Bot replies as they’re written**. The choice stays in this browser.
In Sessions, a small moving mark shows when Hermes is thinking or using a tool.
Words appear as they arrive. For immediate updates without smoothing, choose
**Settings → General → Sessions → Show replies instantly**. Turn on **Wider reading
column** for longer lines on a large display. **Reduce motion** affects both modes.
In either mode you can stop a reply or queue your next message while the Bot works.

## Settings and connections

Search Settings in English or Arabic. Open **Apps → Connections** from either
sidebar or search the command palette for MCP.

- Open **Tools and profile** from a Bot or session to check **Profile connections**.
  **Refresh** reads the status again. **Manage Apps** opens the Bot that owns the
  profile. The chat’s enabled toolsets and approval rules still apply.
- **Apps by Bot** shows each Bot's MCP servers and linked accounts. Search for
  an app, or open a Bot to test a server, sign in or add a server with **New App**.
- **Accounts** lists the hosted connectors the gateway offers. Select the Bot
  before connecting. Sign in with the provider when asked. A catalog listing
  alone gives the Bot no access. Open the app's name to see its tools grouped
  by what they can do. This is the provider's catalog. The account you sign in
  with may have fewer permissions.
- A service can have several accounts. Open it and choose **Add Another Account…**,
  give the new one a name such as `work`, and sign in. The accounts you have stay
  as they are. Each can be signed in again, renamed or disconnected on its own.
  Disconnecting affects every Bot using that account. Tell the Bot which account
  to use by its name; if you don't, Hermes may use the newest one.
- An MCP server takes another account the same way, from its own sheet. Each account
  is listed as an app of its own, with its own name, sign-in, tools and switch.
- **Bots → Overview** shows the selected Bot's apps, connected accounts, skills
  and plugins. Open a row to manage them for that Bot. **Gateway**
  is where you switch servers and check their connection.
- **Skills** lists a Bot's installed skills. Turning one off asks for confirmation.
  **Find more** browses the Hermes hub. Searches include the pages already loaded
  and tell you if outside sources couldn't answer. **Add** prepares a request
  that you review before sending to the main Bot.
- **Plugins** shows the installed Hermes plugins for the chosen Bot. A change
  needs confirmation. If the gateway asks for a restart, save your work first.
- **Memory** searches notes and profile information for the selected Bot. Review
  a note before editing or deleting it. Pending changes appear when the gateway
  exposes them. On older gateways use `/memory pending` in the Bot's own chat.
- **Bots → Model** shows the model for new chats and limits reported by its
  provider. Choose a model or configure a backup for that Bot. A backup can
  receive conversation data automatically, so check the provider before adding it.

Open **Apps → Activity** from either sidebar to see work in progress, decisions
waiting for you, and upcoming routines. **History** shows earlier runs. A failed
routine might have finished some steps. Check the transcript before running it again.

For a Bot with the `whatsapp` profile and the `whatsapp-desk` plugin, open
**WhatsApp Status** beside the chat tools, in the **…** menu or on the profile.
It shows counts and settings. It has no message text or send controls.

- Check **WhatsApp sender**, **Replies to you** and **Reply model** if you
  aren't getting replies. A ready **Reply worker** only means the worker
  responded. These checks can't prove the linked phone is online.
- **Waiting for confirmation, any age** includes older replies the provider
  hasn't confirmed. The oldest time is unknown if any pending reply has no
  reliable timestamp. Check the chat in WhatsApp before considering another send.
- **In the queue now** shows work awaiting processing. **Status changed in
  the last 24 hours** counts recent state changes. A reply may appear in
  more than one section. Avoid adding the counts together.
- **Sent** includes reactions and doesn't confirm delivery. **Unknown** means
  a reply may already have gone out.

It reads when you open it and when you choose **Refresh**. If it says it was read
several times just now, wait a minute.

Right-click a Bot or touch and hold it for the shorter menu. **Share** groups
link and window actions. **Manage Bot** includes renaming, changing the picture,
pausing, hiding and deleting. Rooms have their own **Manage Room** actions.

## Sessions and saved prompts

The two icons in the sidebar header switch between **Bots** and **Sessions**.
Bots opens by default. Sessions replaces the Bot list with independent conversations
on the gateway. Type on the start page or choose **+**. Attach files with **+** in
the message box, by pasting or by dropping them. Below the box, choose the model and
thinking level for this session when the gateway lists them. Sending the first message
or file saves the session on the gateway.

New sessions use the shared work profile. To give one a Bot's tools and memory instead,
open **Advanced** below the box and choose the Bot. This applies to one session and stays
separate from your chat with that Bot. Each profile keeps its own unsent draft, and
existing sessions stay on their original profile. Text and files waiting to be sent
are kept in this browser if you reload the page. Files are kept for up to a week and deleted
when you send them, remove them or sign out. The browser holds up to 40 files or 100 MB in
all. Voice notes and files that don't fit are named below the box, so you can add them again.

Choose the session title, then **Tools and profile** to see the model, approval
mode, enabled toolsets and loaded tools. In a Bot chat, right-click the Bot or open
its profile and choose **Bot Settings → This Chat**. On a phone you can also use **More**.

While a Bot works, its bubble shows the Bot's face, three dots and, after five
seconds, elapsed time. Reduce Motion keeps the face and dots still.

Select the bubble or its arrow to see the steps so far. In Simple view, they
open beside the conversation or below the bubble if space is tight. Select a
step to see more detail. When the reply arrives, the line under it opens the
same list. It stays closed until you open it. Advanced view shows individual
calls and their details inline. A failure is visible only when Hermes provides
the outcome or the app retained it.

The session title menu also has **Find in Session** and, when supported,
**Export Session**. The model button opens controls for this session's model,
thinking level and context when the gateway reports them. On a phone, use the
title menu. These controls leave the profile's default model alone.

Drag the list edge or use its arrow keys to resize the sidebar. Bots and Sessions
share its width and collapsed state, kept in this browser. If a session is unavailable,
you can still copy an unsent draft stored in this browser.

Right-click a session and choose **Open in new tab** to keep the current one
open alongside it. With two or more tabs, use the strip above the conversation
or the tab count on a phone. Closing a tab keeps the session and its draft.
The browser remembers up to 20 open session IDs per gateway and clears them
when you sign out. The demo keeps them only until you reload.

Type in **Search sessions**, then choose **Search messages** to look inside
the sessions in the list. Open a result to find the matching text in context.
Offline search covers loaded messages. For spelling variants in Arabic or
older gateways, the app reads up to 12 additional transcripts per search,
shared across profiles. The list flags incomplete results.

Choose **Load older sessions** at the bottom to extend the list. To explore a
different answer from a message, choose **Branch from Here…** in its menu.
Review and edit the excerpt, then choose **Open New Session**. A new tab on
the same profile holds the words in an unsent draft. The original stays open.
This copies a bounded excerpt and omits files, code blocks and tool results.

To copy the full stored history, wait for the session to finish and choose
**Duplicate session…** from its menu. Hermes copies the messages and saved
tool results on the same profile. Your unsent draft stays in the original.

To pick a session up on your phone or another computer, choose **Continue on
another device** from its menu. It shares or copies a link, which holds IDs and
never a title or message. The other device must be able to open that address and
be signed in. In the Mac app, or on a page opened at `localhost`, it copies a
code instead, unless the page was built with `VITE_USUALBOT_PHONE_ORIGIN` set to
the same server's Tailscale address, such as `https://bot.example.ts.net` (no
port, path or closing slash). Then it gives a link there. On the other device, paste the code or link in **Search sessions**.
Your unsent draft goes along only if draft sync is on in both browsers.

Each session has its own draft. You can search, rename,
pin and archive sessions. These choices stay local by default. To share them,
turn on **Settings → General → Sessions → Sync session names, pins and archive**
in each browser signed into the same gateway. The private server stores session
IDs, edited names, pins and archive marks. It never syncs messages, previews,
drafts or generated branch names. The first import fills missing fields. Later
edits update only the fields you changed. Switching it off stops syncing here.
Signing out deletes the shared session labels for this gateway.
**Sync unsent session drafts** is a separate opt-in on each browser. The
private server stores the draft text for up to 30 days after an edit. Attachments,
quotes, Bot chats and messages waiting to send stay local. If another browser
edited the same draft, compare the copies before choosing one or keeping both.
**Delete Synced Drafts** removes the server copies.

If the connection drops during a send, check the unconfirmed message before
trying again. **Check Again** looks for the gateway's copy. **Put in Message Box**
restores the text for review without sending. Attach files again if necessary.
When an answer is missing, **Ask to Continue** sends a follow-up only on request.
Check what a tool already did before repeating a request.
Switch back to Bots to return to your chat. Find pending approvals in
**Apps → Waiting on you** or in the chat. In the narrow rail, open Apps from the
account menu at the bottom.

### Quoting and reading replies

Select words in one message and choose **Add to chat** (⌃⌘L on a Mac,
Ctrl+Alt+L elsewhere). The short quote goes where you were typing. Press
it to read the whole passage or remove it. Add your own words and send.
The full passage goes with them. **Reply** still quotes the whole message
above the box. Quotes in drafts stay in this browser.

In Simple view, select the step count under a Bot reply or the line above a
Session answer to see its work. It opens in the same right-hand panel during
and after the reply. Choose another answer to switch the panel, or select the
same line again to close it. On narrow screens the list opens in place.

When a Bot is paused, select the pause icon beside its name to see when
it paused and choose **Resume**. You can keep sending messages while its
routines are paused.

In Sessions, the panel includes the updates between steps. **Worked for**
shows a duration when the page saw the full turn and it took at least five
seconds. The step count includes repeated calls. Advanced view shows
individual calls and their results inline. **Stop** asks Hermes to interrupt the current reply. If confirmation
doesn't arrive, check the status before trying again.

### Choosing when Hermes asks

Right-click the Bot's name at the top of a chat and choose **Approvals…**.
On a phone, open **More**. In Sessions, use the session title menu.
On a request, choose **More → Approval Settings…**. You still need to answer
a request that's already waiting.

- **Run without asking** lets this chat run risky commands, including ones
  that change or delete files. The **Approvals…** menu item shows
  when this chat or its profile skips requests. Open it and choose **Ask as
  usual** to follow the profile's setting again.
- In **Settings → Bots**, choose the Bot and open **Approvals**. **Always
  ask** leaves the decision to you. **Smart** lets a model assess commands
  and approve some on your behalf. **Never ask** applies across that profile.
  Check any chat overrides and saved rules separately.

These settings control command approvals. An app can still require sign-in,
access to an account or its own confirmation.

### A Bot's earlier chats

Move the pointer to the top of a Bot chat or use Tab to reveal **Sessions**.
On a phone, choose **More → Sessions**.
New Chat asks for confirmation and starts fresh. One chat stays active for each Bot.
Open an earlier session to read, find, copy or export its latest 500 messages.
On gateways that return a cursor, Find looks further back by itself when nothing loaded
matches, up to 3,000 messages at a time. Choose **Stop** to end it or **Keep Looking** to
go on. At the oldest match, **Previous match** looks for an older one. You can also choose
**Load Older Messages** for one page. Copy and Export apply to the pages you've loaded.
Copy and export can include sensitive words. Check the text before sharing it.

Search the session names and previews, or choose **Search messages** to look inside earlier
chats. **Continue** makes an editable excerpt of recent messages. To bring over just a
passage, select it in the reader and choose **Add to Message**. Review the text and add it
to your draft. You decide when to send it. **Go To** jumps to a day, question or reply
heading in the loaded conversation. The command palette also lists these actions.

| Action | Mac | Other keyboards |
| --- | --- | --- |
| Sessions | ⌃⌘J | Ctrl+Alt+J |
| New Chat | ⌃⇧⌘J | Ctrl+Alt+Shift+J |
| Go To | ⌃⌘G | Ctrl+Alt+G |
| Saved Prompts | ⌃⌘P | Ctrl+Alt+P |

Use **+ → Saved Prompts** in a chat or room to save the current draft or write a reusable
prompt. Selecting a prompt inserts it for editing. Names, pins, archive marks and saved
prompts stay in this browser and are removed at sign-out. Archive only hides the list entry.
Choose **Save as Prompt** on one of your own messages to reuse it. Type `/prompts` in
the composer to open the list. If your Bot uses that command, try `/saved-prompts` or
the keyboard shortcut. A prompt such as `Review {{domain}} before {{date}}` asks you
to fill each blank once and shows a preview before insertion.

The command palette also finds the names and previews of earlier chats kept on this
device. Use the Sessions dialog for message searches and synced history.

The web server keeps a per-account index of up to 500 earlier session IDs and dates per
profile. When a browser with older local history opens Sessions it contributes up to 100
recent entries. A chat retired without any iolite client seeing it may be absent.
Previews stay local. Explicit sign-out clears the index. The list shows up to 500 sessions
including the current one.

## While a Bot works

Ask a separate question with `/btw`. A speech bubble appears in the message box.
Select it to read and copy the answers or dismiss a question. A spinner means
a reply is pending. A dot marks a new answer or an error.

The activity card groups the current goal, progress and background tasks.
Branch and usage details open from compact buttons.
**Queued** shows messages waiting for a turn. On small screens, tap a folded
strip to see its details. You can edit or remove a message, or send it now
when available. Stopping a reply can leave messages on hold. Check them before choosing
**Resume**. Stopping the current reply leaves a goal in place. To end the goal too, open
the goal and choose **Stop Goal**.

Scroll up to read during a reply. Use the down arrow to return to the latest message.
Right-click or touch and hold a message for its full menu. On a wide screen, reactions
and Reply sit beside the message when you hover or focus it.

## Find a file

Choose **Apps → Library**. Filter by chat and type, search a name or link, and use
**Sort and filter** to choose name, date, order and time range. The last seven days
include today. The library shows items from conversations available in this browser.

## How it works

```
your browser ──► iolite for the web (your server) ──► your Hermes gateway
```

A browser can't talk to a Hermes gateway directly: the gateway refuses other websites, and its
sign-in for apps only returns to the device itself. So a small server sits in between. It signs in
to your gateway, keeps the sign-in, and passes the page's messages to the gateway and back. The
chats themselves run in your browser, as they do in the Mac app.

**There's no login of its own.** Whoever can open the page can use your gateways: chat with your
Bots, approve what they run and open their terminals. Keep it where only you can reach it. The
setup below puts it on your tailnet; if you put it anywhere else, put your own sign-in in front of
it (a proxy with single sign-on, for example).

## What's not on the web

The ⌥Space Quick Message panel, the menu bar, Built-in Tailscale and starting at login are Mac or
iPhone only. Sharing from other apps works only into the installed app, where the browser offers it
(Chrome on Android, mainly). Dictation uses your gateway's speech-to-text, since a browser has no
private on-device dictation. A few keyboard shortcuts the browser keeps for itself have other keys
on the web, such as ⌥⌘F for Find in Chat (⌘F stays the browser's); press ? (or ⌃⌘/, Ctrl+Alt+/ on
Windows and Linux) to see them. Report a Problem can't add a screenshot, and forgets what it
recorded when you reload the page.

Push to talk works only while iolite's page is in front, with Right ⌥, ⌘ or ⌃ (Right Alt or Ctrl
on Windows and Linux); set it in Settings › General. Adding a picture of your screen asks the
browser each time. Scan, on a phone, takes a photo without finding the page's edges. A voice note
recorded on the web shows in the Mac and iPhone apps as an audio file, with its transcript.

## What you need

- **A computer that runs Docker** and stays on: a home server, a NAS, a small VPS, or the Mac or
  PC your gateway runs on. It needs Git and Docker Compose too, as it builds iolite itself.
- **Your Hermes gateway**, with its Webapp on and a sign-in set up, as in
  [Getting started](getting-started.md#2-get-your-gateway-ready). The server, not your browser,
  must be able to reach it.
- **For the setup below, a [Tailscale](https://tailscale.com) account**, with MagicDNS and HTTPS
  certificates turned on in the admin console (DNS page). The free plan is enough.

## Run it on your tailnet

This is the recommended setup. The container joins your tailnet as its own device, `usual-bot`,
and is reachable only there, over `https`. It can also reach a gateway on your tailnet.

1. Make an auth key in Tailscale's admin console (Settings › Keys). A one-off key is enough; tag
   it if your access rules use tags.
2. Get the source:

   ```sh
   git clone https://github.com/3mrr4dy/iolite.git
   cd iolite/Web
   ```

3. Build and start it. The first build takes a few minutes:

   ```sh
   export USUALBOT_COMMIT=$(git rev-parse HEAD)
   TS_AUTHKEY=tskey-auth-… docker compose up -d --build
   ```

4. Open `https://usual-bot.<your-tailnet>.ts.net` on any device on your tailnet. The first visit
   can take a minute while Tailscale gets the certificate.

## Sign in to your gateway

1. Enter your gateway's address as the server reaches it, with its port: for example
   `http://100.101.102.103:9120` for a gateway on your tailnet, or `https://hermes.example.com`.
   Plain `http` works only for private and tailnet addresses. Without `http://` or `https://`, a
   private or tailnet IP address, a one-word machine name or a `.local` name gets `http`, and
   other names `https`, as in the apps.
   A gateway behind a proxy at a path (`https://example.com/hermes`) can't be added here, though
   the apps take one: give it a name or a port of its own.
2. **Username and password:** sign in right there.
   **Single sign-on (OIDC) or Nous:** open the gateway's sign-in page from the link the page shows
   and sign in. Your browser then lands on a `http://127.0.0.1…` address that doesn't load. Copy
   that address and paste it into iolite within two minutes.

The sign-in stays on the server, shared by every browser you open the page in, and renews itself.
In a standalone installation you can add another gateway in Settings. In a managed deployment
with a pinned public origin, the operator configures the shared gateway. The signed-in browser
uses that gateway without changing its credentials.

## Notifications

1. Install the iolite plugin on your gateway: notifications need version 0.21.0 or later.
   Settings › Plugins installs or updates it in every Bot.
2. In each browser you want them in, open Settings › Notifications, click **Turn On
   Notifications** and allow them. **Send Test** checks receipt by this browser.
   Operating system settings control whether you see it. On an iPhone or iPad, first
   add the page to your Home Screen (Share › Add to Home Screen) and open it from there: Safari only
   sends notifications to Home Screen apps.

On iOS or iPadOS 16.4 or later, open the app from your Home Screen and sign in there.
If a test is late, use **Sign Up Again and Test**. To hear replies with the browser
closed when another app is registered, turn on **Always notify this browser**.
A tapped alert waits up to five minutes for the page to open and finish sign-in.

Each browser joins the same notifications as your Mac and iPhone: the device you're using hears
first, the others 20 seconds later unless you've read the chat. A browser with no iolite tab
open is notified only when you have no Mac or iPhone signed up, so you don't hear everything twice.
To be notified in a browser anyway, turn on **Always notify this browser** in Settings ›
Notifications.

While an iolite tab is in front, what a Bot says in another chat shows inside the page. To choose
what a Bot or a room alerts you about, pick **All**, **Only When It Needs Me** or **Nothing** under
**Bots and rooms** in Settings › Notifications, or mute it for a while. With plugin 0.17.0 or later
the choice is the same on all your devices; with an older one it's this browser's.

In Chrome and Edge, a notification that asks for your OK has **Allow once** and **Don't allow**, and
a question with one or two choices shows them as buttons. iolite opens a tab to give your answer
if none is open. Other browsers show no buttons: click the notification to answer in the chat.

Browsers need `https` (or `localhost`) for notifications and the microphone, which the tailnet
setup gives you. On plain `http`, alerts show only while the tab is open.

To use iolite as an app of its own, with the unread count on its icon, choose **Install iolite**
in Settings › General (Chrome and Edge), or add it to your Home Screen on an iPhone or iPad.

## Updates

An image you build doesn't check for updates. To update, get the latest source and build it again,
from `iolite/Web`:

```sh
git pull
export USUALBOT_COMMIT=$(git rev-parse HEAD)
TS_AUTHKEY=tskey-auth-… docker compose up -d --build
```

Compose asks for `TS_AUTHKEY` every time; give it the same key as before. `docker compose pull`
doesn't update iolite.

Your gateways and sign-ins are kept in the `usual-bot-data` volume, and the tailnet device in
`tailscale-state`. `docker compose down -v` deletes both. A browser tab still open from before the
update says **Reload to use the new version**.

### Coming from another folder

Compose puts a project name before each volume's, such as `usual-bot_usual-bot-data`. This setup
always uses `usual-bot`, which is also what the original's setup used in its `usual-bot` folder, so
starting iolite there takes over that server, its address and its sign-ins.

If you ran it from a folder with another name, such as `Web`, your volumes start with that name in
lower case. Check with `docker volume ls`, and keep using them by adding the name to each command:
`docker compose -p web up -d --build`.

### Run the original Usual Bot

The original project, [Usual Bot by Usual Labs](https://github.com/usual-labs/usual-bot), publishes
its own image, with its own look, features and versions. To run that instead of iolite, from
`iolite/Web`:

```sh
export USUALBOT_WEB_IMAGE=ghcr.io/usual-labs/usual-bot-web:latest USUALBOT_WEB_PULL=never
docker pull "$USUALBOT_WEB_IMAGE" &&
  TS_AUTHKEY=tskey-auth-… docker compose up -d --no-build
```

Run the same lines to update it. In place of `:latest` you can pin one of its versions, such as
`:0.7.0`. It uses the same address and volumes, so only one of the two runs at a time. Back up the
`usual-bot-data` volume before you switch, as one may not read what the other saved.

To go back to iolite, clear both settings and [update](#updates) as above:

```sh
unset USUALBOT_WEB_IMAGE USUALBOT_WEB_PULL
```

## Other ways to run it

Without Tailscale, [build the image](#build-it-yourself), run it on its own and put your own `https`
and sign-in in front:

```sh
docker run -d --name usual-bot -p 127.0.0.1:8080:8080 -v usual-bot-data:/data \
  -e USUALBOT_HOSTS=bot.example.com usual-bot-web
```

To update it, `git pull`, build the image again, remove the old container with
`docker rm -f usual-bot`, and run the same command. The volume keeps your sign-ins.

The server answers only at IP addresses, `localhost`, `*.ts.net` names and the names in
`USUALBOT_HOSTS`, which stops other websites from reaching it through your browser.

| Setting | What it does |
| --- | --- |
| `PORT` | The port the server listens on. Default `8080`. |
| `HOST` | The address it listens on. The image listens on all of them; the tailnet setup uses `127.0.0.1`, inside the container's own network. |
| `USUALBOT_HOSTS` | Extra host names the page may be opened at, comma-separated. |
| `USUALBOT_ALLOWED_GATEWAYS` | Only these gateway addresses can be added, Hermes Cloud machines included, comma-separated. Empty allows any. |
| `USUALBOT_UPDATES` | Leave it at `0`, the default in images you build. `1`, set in the original's images, checks every six hours for a newer image of the original, not of iolite. |
| `USUALBOT_DATA` | Where the server keeps its file. `/data` in the image. |

## Your data

The server keeps one file in its volume, `/data/state.json`: your gateways, their sign-ins, and the
sidebar sections and pinned chats shared by your browsers. It's readable only by the server's
user, but not encrypted: treat the volume like a password store. Removing a gateway in the page
deletes its sign-in. Passwords you add to a Bot's Vault pass through the server on their way to the
gateway; it doesn't keep them.

Link previews in replies are fetched by the server, so the sites see the server's address, not
yours. It fetches only pages on the public internet. Turn them off in Settings › General › Show
link previews.

Each browser keeps its own appearance, drafts, notification choices, pinned messages, snoozed chats
and an offline copy of your chats, so you can read them while the gateway is away. Signing out of a
gateway removes them. On the managed public host, **Sign Out** ends only the current browser
session, including its other tabs. Other devices keep their sessions. Wait for the sign-in page
before leaving a shared computer. A Bot's pause and each chat's notifications stay on your gateway, so every
device sees them.

## Build it yourself

```sh
git clone https://github.com/3mrr4dy/iolite.git
cd iolite
docker build -f Web/Dockerfile --build-arg COMMIT=$(git rev-parse HEAD) -t usual-bot-web .
```

The [tailnet setup](#run-it-on-your-tailnet) does this for you. For any other, start the image with
the [run command](#other-ways-to-run-it) on that machine.

To work on it, see [Web/AGENTS.md](../../Web/AGENTS.md):
`cd Web && pnpm install && USUALBOT_DEMO=1 pnpm dev` opens a made-up team of Bots at
`http://localhost:5173` without a gateway.

## When something's wrong

- **"This server isn't set up to be opened at …"**: add that host name to `USUALBOT_HOSTS`.
- **Can't reach the gateway:** the address must work from the server. With the tailnet setup,
  check the `usual-bot` device can reach the gateway's device in your access rules.
- **Too many sign-in attempts:** the gateway allows ten password attempts a minute, and sees all of
  them coming from your server. Wait a minute.
- **No notifications:** check the plugin is 0.21.0 or later (Settings › Notifications), that the
  browser allows them, and on iPhone that you opened the Home Screen app, not Safari.

The [troubleshooting guide](troubleshooting.md) covers gateway messages, which are the same as in
the apps.
