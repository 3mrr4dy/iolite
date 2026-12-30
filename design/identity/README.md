# Usual Bot artwork

<img src="avatar.png" alt="Io, a tilted lilac stone with two eyes and a speech bubble tip" width="96" height="96">

Io is the default mark. The artwork uses lilac `#BAACFF`, ink `#181425` and porcelain
`#FBFAFD`. Keep the stone’s tilt, eye spacing and speech bubble tip intact.

| Surface | File | Pixels |
| --- | --- | --- |
| Account picture | [Avatar](avatar.png) | 512 × 512 |
| Account header | [Cover](cover.png) | 1500 × 500 |
| Project header and store feature graphic | [PNG](feature.png) · [Editable SVG](feature.svg) | 1024 × 500 |
| iPhone app | [Square icon](../../App/Assets.xcassets/AppIcon.appiconset/ios-1024.png) | 1024 × 1024 |
| Mac app | [Framed icon](../../App/Assets.xcassets/AppIcon.appiconset/icon-1024.png) | 1024 × 1024 |
| Store and web app | [Square icon](../../Web/public/icon-512.png) | 512 × 512 |
| Android browser install | [Maskable icon](../../Web/public/icon-maskable-512.png) | 512 × 512 |

The Mac export already includes its margins. The maskable version keeps the tip inside
the central circle with a radius of 40% of the tile width. Android notification badges
use [the transparent silhouette](../../Web/public/badge-96.png) so the system can tint it.

The [web manifest](../../Web/public/manifest.webmanifest) and [HTML](../../Web/index.html)
use versioned icon URLs. Keep that revision in step with the notification icons in
[`sw.js`](../../Web/public/sw.js), [the page](../../Web/src/model/notifications/shelf.ts)
and [the tab](../../Web/src/model/notifications/favicon.ts). Keep the installation ID stable.
