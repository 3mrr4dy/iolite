import Foundation
import Testing

@testable import HermesKit
@testable import UsualUI

/// A picture that couldn't be read is read again once the gateway is back.
struct PictureRetryTests {
    @Test func aFailedPictureIsTriedAgainOnceTheGatewayIsBack() {
        var retry = PictureRetry()
        retry.started()
        retry.finished(loaded: false)
        #expect(retry.attempt == 0)
        retry.cameOnline()
        #expect(retry.attempt == 1)
        // Read this time: coming back again asks for nothing.
        retry.started()
        retry.finished(loaded: true)
        retry.cameOnline()
        #expect(retry.attempt == 1)
    }

    @Test func aReadCutAsYouLeftCanFailAfterTheGatewayIsBack() {
        var retry = PictureRetry()
        retry.started()
        retry.cameOnline()
        #expect(retry.attempt == 0)
        retry.finished(loaded: false)
        #expect(retry.attempt == 1)
        // The new try failing with the link up isn't tried over and over.
        retry.started()
        retry.finished(loaded: false)
        #expect(retry.attempt == 1)
    }
}

#if os(macOS)
    import AppKit
    import SwiftUI

    /// The same, in the views: a reply's picture, and one you sent from another device.
    @MainActor @Suite(.serialized, .hostedTimeLimit) struct PictureRetryViewTests {
        @Observable final class Link {
            var isOnline = false
        }

        private struct Host<Picture: View>: View {
            let link: Link
            let store: MediaStore
            @ViewBuilder let picture: Picture

            var body: some View {
                picture
                    .environment(\.gatewayOnline, link.isOnline)
                    .environment(\.media, store)
                    .environment(\.fileOwner, FileOwner(profile: "scout", session: nil))
            }
        }

        private func png(wide: Int = 8) throws -> Data {
            let bitmap = try #require(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: wide, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            return try #require(bitmap.representation(using: .png, properties: [:]))
        }

        /// Shows `picture` with no gateway to read it from, then brings the gateway back.
        private func comesBack(_ path: String, maxPixels: Int, _ picture: some View) async throws {
            var reads = 0
            let store = MediaStore(auth: {
                reads += 1
                return nil
            })
            let link = Link()
            let window = FocusWindow.make(width: 400, height: 300)
            window.contentView = NSHostingView(rootView: Host(link: link, store: store) { picture })
            let layOut = { () -> Void in window.contentView?.layoutSubtreeIfNeeded() }
            try await poll("the first read", every: .milliseconds(10), step: layOut) { reads == 1 }

            store.demoFiles[path] = try png()
            link.isOnline = true
            let key = DecodedImages.key(
                .gateway(path), owner: FileOwner(profile: "scout", session: nil), maxPixels: maxPixels)
            try await poll("the picture", every: .milliseconds(10), step: layOut) {
                DecodedImages.shared.entry(key) != nil
            }
        }

        @Observable final class Owner {
            var owner = FileOwner(profile: "scout", session: "chat")
        }

        private struct OwnedHost<Picture: View>: View {
            let current: Owner
            let store: MediaStore
            @ViewBuilder let picture: Picture

            var body: some View {
                picture.environment(\.media, store).environment(\.fileOwner, current.owner)
            }
        }

        /// One view, handed another chat's file at the same path: it reads that one, and never keeps
        /// the first chat's as it.
        private func reads(_ path: String, maxPixels: Int, _ picture: some View) async throws {
            let store = MediaStore(auth: { nil })
            let current = Owner()
            let first = try png(), second = try png(wide: 16)
            store.demoFiles[path] = first
            let window = FocusWindow.make(width: 400, height: 300)
            window.contentView = NSHostingView(rootView: OwnedHost(current: current, store: store) { picture })
            let layOut = { () -> Void in window.contentView?.layoutSubtreeIfNeeded() }
            let kept = { (owner: FileOwner) in
                DecodedImages.shared.entry(DecodedImages.key(.gateway(path), owner: owner, maxPixels: maxPixels))?.data
            }
            let chat = current.owner
            try await poll("the chat's", every: .milliseconds(10), step: layOut) { kept(chat) != nil }
            store.demoFiles[path] = second
            current.owner = FileOwner(profile: "scout", session: "side")
            try await poll("the session's", every: .milliseconds(10), step: layOut) { kept(current.owner) != nil }
            #expect(kept(chat) == first)
            #expect(kept(current.owner) == second)
        }

        @Test func aReplysPictureFollowsItsChat() async throws {
            let path = "attachments/\(UUID().uuidString).png"
            try await reads(
                path, maxPixels: ReplyImageLoading.maxPixels, ReplyImage(source: .gateway(path), name: "chart.png"))
        }

        @Test func aSentPictureFollowsItsChat() async throws {
            let path = "attachments/\(UUID().uuidString).png"
            try await reads(path, maxPixels: 400, AttachmentTile(kind: .image, name: "photo.png", gatewayPath: path))
        }

        @Test func aRepliesPictureComesOnceTheGatewayIsBack() async throws {
            let path = "/retry/\(UUID().uuidString).png"
            try await comesBack(
                path, maxPixels: ReplyImageLoading.maxPixels, ReplyImage(source: .gateway(path), name: "chart.png"))
        }

        @Test func aPictureSentFromAnotherDeviceComesOnceTheGatewayIsBack() async throws {
            let path = "/retry/\(UUID().uuidString).png"
            try await comesBack(
                path, maxPixels: 400, AttachmentTile(kind: .image, name: "photo.png", gatewayPath: path))
        }
    }
#endif
