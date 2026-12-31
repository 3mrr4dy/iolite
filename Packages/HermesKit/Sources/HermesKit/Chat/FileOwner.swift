import Foundation

/// Whose files a chat names, and the chat they're named in. The gateway reads an absolute path as
/// the profile alone, but a relative one (`attachments/clip.mp4`) in the workspace of the session
/// that names it: the same words in two of a Bot's chats can be two files.
public struct FileOwner: Hashable, Sendable {
    public let profile: String
    /// The stored ID of the chat's session; `nil` when it isn't known here, as in a room. Never
    /// another chat's in its place: that would show that chat's file.
    public let session: String?

    public init(profile: String, session: String?) {
        self.profile = profile
        self.session = session
    }

    /// The files a chat with `contact` names: a Bot's own chat, or one of its sessions.
    public init(_ contact: Contact) {
        self.init(profile: contact.details?.profile ?? contact.id, session: contact.chatID)
    }

    /// A Bot answering in a room, in a session the app isn't told of.
    public init(roomMember contact: Contact) {
        self.init(profile: contact.details?.profile ?? contact.id, session: nil)
    }

    /// What tells the file at `path` from every other: every cache of files goes by this. Two of a
    /// profile's chats share an absolute path's file, and never a relative one's.
    public func key(for path: String) -> String {
        [profile, Self.isRelative(path) ? session ?? "" : "", path].joined(separator: "\u{0}")
    }

    static func isRelative(_ path: String) -> Bool {
        !path.hasPrefix("/") && !path.hasPrefix("~") && !path.lowercased().hasPrefix("file:")
    }
}
