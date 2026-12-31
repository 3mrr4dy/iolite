import Foundation

/// Where a file named in a chat comes from.
public enum MediaSource: Hashable, Sendable {
    /// A path on the gateway, read as the message's `FileOwner`.
    case gateway(String)
    case web(URL)
}

/// A file the ⌥Space panel asked the main window to show beside its chat or room.
public struct FileRequest: Equatable, Sendable {
    public let contactID: Contact.ID
    public let source: MediaSource
    public let name: String
    /// Whose files a gateway path names: the chat's Bot, or a room reply's author.
    public let owner: FileOwner?

    public init(contactID: Contact.ID, source: MediaSource, name: String, owner: FileOwner?) {
        self.contactID = contactID
        self.source = source
        self.name = name
        self.owner = owner
    }
}
