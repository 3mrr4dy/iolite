import Foundation
import Testing

@testable import HermesKit
@testable import UsualUI

struct FileViewerTests {
    @Test func picksTheViewerByType() {
        #expect(FileKind(path: "/home/h/report.pdf") == .pdf)
        #expect(FileKind(path: "Notes.MD") == .markdown)
        #expect(FileKind(path: "docs/plan.markdown") == .markdown)
        #expect(FileKind(path: "/tmp/chart.PNG") == .image)
        #expect(FileKind(path: "/tmp/photo.heic") == .image)
        #expect(FileKind(path: "/tmp/data.csv") == nil)
        #expect(FileKind(path: "/tmp/memo.m4a") == nil)
        #expect(FileKind(path: "README") == nil)
    }

    @Test func aFileIsTheSameWithOrWithoutItsBytes() {
        let path = MediaSource.gateway("/tmp/chart.png")
        let sent = ViewedFile(
            source: path, name: "chart.png", owner: FileOwner(profile: "ops", session: nil), kind: .image,
            data: Data([1, 2]))
        let named = ViewedFile(
            source: path, name: "chart.png", owner: FileOwner(profile: "ops", session: nil), kind: .image)
        #expect(sent == named)
        #expect(sent.hashValue == named.hashValue)
        #expect(
            sent
                != ViewedFile(
                    source: path, name: "chart.png", owner: FileOwner(profile: "atlas", session: nil), kind: .image))
    }

    @Test func aFileNamedInAnotherChatIsAnotherFile() {
        let chat = FileOwner(profile: "ops", session: "chat"), session = FileOwner(profile: "ops", session: "side")
        let path = MediaSource.gateway("attachments/plan.md")
        #expect(
            ViewedFile(source: path, name: "plan.md", owner: chat, kind: .markdown)
                != ViewedFile(source: path, name: "plan.md", owner: session, kind: .markdown))
    }

    @Test func sharingOneFileNeverSendsAnotherOfTheSameName() throws {
        let first = try #require(MediaLoading.temporaryFile(Data("one".utf8), name: "plan.md"))
        let second = try #require(MediaLoading.temporaryFile(Data("two".utf8), name: "plan.md"))
        #expect(try Data(contentsOf: first) == Data("one".utf8))
        #expect(second.lastPathComponent == "plan.md")
    }

    @Test func aRequestOpensOnlyInItsOwnChat() {
        let request = FileRequest(
            contactID: "atlas", source: .gateway("/tmp/plan.md"), name: "plan.md",
            owner: FileOwner(profile: "atlas", session: nil))
        #expect(
            ViewedFile(request, for: "atlas")
                == ViewedFile(
                    source: .gateway("/tmp/plan.md"), name: "plan.md", owner: FileOwner(profile: "atlas", session: nil),
                    kind: .markdown))
        #expect(ViewedFile(request, for: "forge") == nil)
        let unknown = FileRequest(contactID: "atlas", source: .gateway("/tmp/a.csv"), name: "a.csv", owner: nil)
        #expect(ViewedFile(unknown, for: "atlas") == nil)
    }
}
