# iolite artwork

<img src="avatar.png" alt="Io, a tilted lilac stone with two eyes and a speech bubble tip" width="96" height="96">

The product is **iolite**, always lowercase. Io is its assistant and its mark. The artwork uses lilac `#BAACFF`, ink `#181425` and porcelain
`#FBFAFD`. Keep the stone’s tilt, eye spacing and speech bubble tip intact.

| Surface | File | Pixels |
| --- | --- | --- |
| Account picture | [Avatar](avatar.png) | 512 × 512 |
| Account header | [Cover](cover.png) | 1500 × 500 |
| Project header and store feature graphic | [PNG](feature.png) · [Editable SVG](feature.svg) | 1024 × 500 |
| iPhone app | [Default](../../App/Assets.xcassets/AppIcon.appiconset/ios-1024.png) · [Dark](../../App/Assets.xcassets/AppIcon.appiconset/ios-1024-dark.png) · [Tinted](../../App/Assets.xcassets/AppIcon.appiconset/ios-1024-tinted.png) | 1024 × 1024 |
| Mac app | [Framed icon](../../App/Assets.xcassets/AppIcon.appiconset/icon-1024.png) | 1024 × 1024 |
| iPhone launch screen (SwiftUI app) | [Light](../../App/Assets.xcassets/LaunchMark.imageset/mark@3x.png) · [Dark](../../App/Assets.xcassets/LaunchMark.imageset/mark-dark@3x.png) | 120 pt at 1×, 2× and 3× |
| iPhone launch and setup (phone app) | [Light](../../Mobile/ios/App/Assets.xcassets/IoLaunch.imageset/IoLaunch@3x.png) · [Dark](../../Mobile/ios/App/Assets.xcassets/IoLaunch.imageset/IoLaunch-dark@3x.png) | 120 pt at 2× and 3× |
| Mac menu bar (SwiftUI app) | [Outline](../../App/Assets.xcassets/MenuBarMark.imageset/menu-bar-mark.svg) | Vector, 18 pt |
| Widgets | [Outline](../../Widgets/Assets.xcassets/IoMark.imageset/io-mark.svg) | Vector |
| Store and web app | [Square icon](../../Web/public/icon-512.png) | 512 × 512 |
| Android browser install | [Maskable icon](../../Web/public/icon-maskable-512.png) | 512 × 512 |

The dark iPhone icon is transparent apart from the lilac stone, so iOS supplies the backdrop and it
shows through the eyes. The tinted one is opaque greyscale, for iOS to colour. The phone app has its own
copies in `Mobile/ios/App/Assets.xcassets`; keep them the same.

The Mac export already includes its margins. Its 16 and 32 pixel sizes open the eyes a little, in
place, or they close up. The `AppIconDev` copies carry a DEV badge, without its letters at those sizes. The maskable version keeps the tip inside
the central circle with a radius of 40% of the tile width. Android notification badges
use [the transparent silhouette](../../Web/public/badge-96.png) so the system can tint it.

The menu bar and widget outlines are copies of [the desktop app's](../../Desktop/IoTemplate.svg):
one colour with the eyes cut out, so the system can tint them. Change all three together.

The launch marks stand on their own, with no tile: ink on light, lilac on dark, and clear eyes. Both
apps use the same 120 pt art, and the screen that follows shows it at that size and in those colours.

The [web manifest](../../Web/public/manifest.webmanifest) and [HTML](../../Web/index.html)
use versioned icon URLs. Keep that revision in step with the notification icons in
[`sw.js`](../../Web/public/sw.js), [the page](../../Web/src/model/notifications/shelf.ts)
and [the tab](../../Web/src/model/notifications/favicon.ts). Keep the installation ID stable.
