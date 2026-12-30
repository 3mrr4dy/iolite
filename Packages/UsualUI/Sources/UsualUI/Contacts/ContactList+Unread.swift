import HermesKit
import SwiftUI

/// The Unread filter, the unread pill and the Snoozed list.
extension ContactList {
    /// The Unread filter, which a search sets aside.
    var isFiltering: Bool { unreadOnly.wrappedValue && !isSearching }

    /// The snoozed chats, soonest back first. A search lists them with the rest; the rail has no
    /// heading to unfold them with.
    func snoozed(in matching: [Contact]) -> [Contact] {
        guard !isSearching, !compact else { return [] }
        return matching.filter { $0.snoozedUntil != nil }
            .sorted { ($0.snoozedUntil ?? .distantFuture) < ($1.snoozedUntil ?? .distantFuture) }
    }

    /// Pinned chats are tiles, except in the Mac's rail.
    func isTiles(_ block: SidebarBlock) -> Bool {
        #if os(macOS)
            block.isPinned && !compact
        #else
            block.isPinned
        #endif
    }

    /// The rows in order, for the unread pill: not tiles, and not in folded sections.
    func rows(of blocks: [SidebarBlock]) -> [Contact] {
        blocks.filter { !isTiles($0) && !isFolded($0) }.flatMap(\.contacts)
    }

    /// The Snoozed list's heading, which folds and unfolds it, with what it holds when folded.
    func snoozedHeading(_ snoozed: [Contact]) -> some View {
        SectionHeader(
            title: String(localized: "Snoozed"), block: SidebarBlock(section: nil, contacts: snoozed),
            isFolded: !showsSnoozed
        ) {
            withAnimation(.smooth(duration: 0.2)) { showsSnoozed.toggle() }
        } actions: {
            EmptyView()
        }
    }

    var filterBar: some View {
        UnreadFilterBar { withAnimation(.smooth(duration: 0.2)) { unreadOnly.wrappedValue = false } }
    }
}

/// The rows at least partly on screen. An object rather than the list's own state, so scrolling
/// past a row runs the pill's body and not the whole list's.
@MainActor @Observable
final class VisibleRows {
    private(set) var ids: Set<Contact.ID> = []

    func set(_ id: Contact.ID, _ isVisible: Bool) {
        guard ids.contains(id) != isVisible else { return }
        if isVisible { ids.insert(id) } else { ids.remove(id) }
    }
}

/// The unread pill, over the end of the list its chats are past.
struct UnreadJumpLayer: View {
    let rows: [Contact]
    let visible: VisibleRows
    let compact: Bool
    let scroll: (Contact.ID) -> Void

    var body: some View {
        let jump = UnreadJump.find(rows: rows, visible: visible.ids)
        ZStack {
            if let jump {
                UnreadPill(jump: jump, compact: compact) { scroll(jump.target) }
                    #if os(macOS)
                        .railHoverPill(compact)
                    #endif
                    .padding(.top, 10)
                    #if os(macOS)
                        // Clear of the fade over the footer.
                        .zoomedPadding(.bottom, ContactList.footerFade)
                    #else
                        .padding(.bottom, 10)
                    #endif
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: jump?.isBelow == false ? .top : .bottom)
        .animation(.smooth(duration: 0.2), value: jump)
    }
}
