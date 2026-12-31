import HermesKit
import SwiftUI
import Testing

@testable import UsualUI

@MainActor struct DecodedImagesTests {
    @Test func aPathIsKeptApartForEachProfileAndSize() {
        let path = MediaSource.gateway("/home/hermes/chart.png")
        let keys: Set = [
            DecodedImages.key(path, owner: FileOwner(profile: "forge", session: nil), maxPixels: 1400),
            DecodedImages.key(path, owner: FileOwner(profile: "atlas", session: nil), maxPixels: 1400),
            DecodedImages.key(path, owner: FileOwner(profile: "forge", session: nil), maxPixels: 400),
        ]
        #expect(keys.count == 3)
    }

    /// Pictures, audio and video alike: what one chat read is never another's at the same path.
    @Test func aRelativePathIsKeptApartForEachChat() {
        let chat = FileOwner(profile: "forge", session: "chat"), session = FileOwner(profile: "forge", session: "side")
        func image(_ path: String, _ owner: FileOwner) -> String {
            DecodedImages.key(.gateway(path), owner: owner, maxPixels: 400)
        }
        func sound(_ path: String, _ owner: FileOwner) -> String {
            MediaPlayback.key(scope: "window", owner: owner, path: path)
        }
        #expect(image("attachments/a.png", chat) != image("attachments/a.png", session))
        #expect(sound("attachments/a.m4a", chat) != sound("attachments/a.m4a", session))
        #expect(image("/abs/a.png", chat) == image("/abs/a.png", session))
        #expect(sound("/abs/a.m4a", chat) == sound("/abs/a.m4a", session))
        let blocks = [MarkdownBlock.media(path: "attachments/a.png")]
        #expect(
            PicturePile.pictures(in: blocks, owner: chat).map(\.key)
                != PicturePile.pictures(in: blocks, owner: session).map(\.key))
    }

    @Test func aKeptImageComesBackUntilTheLimitPushesItOut() {
        let images = DecodedImages(limit: 1000)
        let entry = DecodedImages.Entry(
            data: Data(count: 10), image: Image(systemName: "photo"), pixels: CGSize(width: 10, height: 10))
        images.keep(entry, as: "a")
        #expect(images.entry("a") === entry)
        let big = DecodedImages.Entry(
            data: Data(count: 10), image: Image(systemName: "photo"), pixels: CGSize(width: 15, height: 15))
        images.keep(big, as: "b")
        // 410 and 910 together pass the 1,000 limit: one of them goes.
        #expect(images.entry("a") == nil || images.entry("b") == nil)
    }
}
