import Foundation
import HermesKit

/// How iPhone's sidebar lists your conversations: all of them by time, or one kind at a time.
enum PhoneSidebarScope: CaseIterable, Identifiable {
    case recent, bots, sessions

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .recent: "Recent"
        case .bots: "Bots"
        case .sessions: "Sessions"
        }
    }
}

/// A Bot's chat, a room or a session, where iPhone lists them together.
enum PhoneConversation: Identifiable, Equatable {
    case chat(Contact)
    case session(SessionRow)

    var id: Contact.ID {
        switch self {
        case .chat(let contact): contact.id
        case .session(let row): row.id
        }
    }

    /// Where it sorts: its newest message, or a chat back from a snooze since.
    var date: Date? {
        switch self {
        case .chat(let contact): contact.orderDate
        case .session(let row): row.lastActive
        }
    }

    /// What you'd go back to, newest first. A Bot you never wrote to isn't there, unless something in
    /// its chat is new, and neither is what you put away: snoozed chats and archived sessions.
    static func recent(chats: [Contact], sessions: [SessionRow]) -> [PhoneConversation] {
        let open = chats.filter { chat in
            chat.snoozedUntil == nil && (chat.orderDate != nil || chat.hasUnread || chat.activity != .idle)
        }
        let all = open.map(Self.chat) + sessions.filter { !$0.isArchived }.map(Self.session)
        return all.enumerated()
            .sorted { left, right in
                let dates = (left.element.date ?? .distantPast, right.element.date ?? .distantPast)
                // Two of one moment keep the order they came in, so they don't trade places.
                return dates.0 == dates.1 ? left.offset < right.offset : dates.0 > dates.1
            }
            .map(\.element)
    }
}

/// What New Session offers to go back to, over its message box.
enum PhoneResume {
    /// More than this is a list, which the sidebar has.
    static let most = 4

    /// How many of `count` rows fit in `room` under the `heading`: none is cut by the message box, and
    /// with the keyboard up, on a small iPhone or in large text there are fewer.
    static func rows(of count: Int, in room: CGFloat, heading: CGFloat, each row: CGFloat) -> Int {
        guard row > 0, room > heading else { return 0 }
        return min(count, most, Int((room - heading) / row))
    }
}

/// What a conversation's row says, worked out apart from its look.
struct PhoneRowFacts: Equatable {
    var title: String
    /// The state in words, else the newest message.
    var detail = ""
    /// `detail` says it's waiting for you.
    var needsYou = false
    var date: Date?
    var unread = 0
    var isMarkedUnread = false
    var isMuted = false
    var isPinned = false

    var hasUnread: Bool { unread > 0 || isMarkedUnread }
}

extension PhoneRowFacts {
    /// A Bot's chat or a room. `draft` is what you left unsent in it.
    init(_ contact: Contact, isMuted: Bool, draft: String?) {
        let preview = contact.preview ?? ""
        let detail: String =
            if let until = contact.snoozedUntil {
                SnoozeWording.line(until)
            } else if contact.activity == .needsYou {
                String(localized: "Waiting for you")
            } else if contact.activity == .working {
                preview.isEmpty ? String(localized: "Working") : String(localized: "Working · \(preview)")
            } else if let draft {
                String(localized: "Draft: \(draft)")
            } else {
                preview.isEmpty ? contact.role ?? "" : preview
            }
        self.init(
            title: contact.name, detail: detail,
            needsYou: contact.activity == .needsYou && contact.snoozedUntil == nil, date: contact.lastActive,
            unread: contact.unreadCount, isMarkedUnread: contact.isMarkedUnread, isMuted: isMuted,
            isPinned: contact.isPinned)
    }

    /// A session. `bot` is who it's with, where that says something.
    init(_ row: SessionRow, contact: Contact?, bot: String?, draft: String?) {
        let activity: Contact.Activity =
            contact?.activity == .needsYou ? .needsYou : row.isRunning ? .working : contact?.activity ?? .idle
        let state: String? =
            switch activity {
            case .needsYou: String(localized: "Waiting for you")
            case .working: String(localized: "Working")
            case .idle: draft.map { String(localized: "Draft: \($0)") }
            }
        // How it began, where its name isn't that already.
        let start = row.title == nil ? nil : row.preview
        self.init(
            title: row.name, detail: state ?? bot ?? start ?? "", needsYou: activity == .needsYou,
            date: row.lastActive, unread: contact?.unreadCount ?? 0, isPinned: row.isPinned)
    }

    /// Unsent words on one line; `nil` with nothing but space in the box.
    static func oneLine(_ draft: String?) -> String? {
        let words = (draft ?? "").split(whereSeparator: \.isWhitespace)
        return words.isEmpty ? nil : words.prefix(40).joined(separator: " ")
    }

    /// The row in one breath: "Forge, waiting for you, 2 unread, 10:44 AM".
    var spoken: String {
        var parts = [title, detail]
        if unread > 0 {
            parts.append(String(localized: "\(unread) unread"))
        } else if isMarkedUnread {
            parts.append(String(localized: "unread"))
        }
        if isPinned { parts.append(String(localized: "pinned")) }
        if isMuted { parts.append(String(localized: "muted")) }
        if let date { parts.append(ContactRow.stamp(for: date)) }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
