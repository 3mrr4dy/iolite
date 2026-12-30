import HermesKit
import SwiftUI

/// Where a chat came to rest: following its end, or at a message, `below` points past its top.
enum ReadingRest: Equatable {
    case end
    case message(row: Int, below: CGFloat)
}

/// Where you were reading in each chat, for as long as the app runs. On iPhone a chat's view goes
/// when you open another, and a chat read further up came back at its end. Kept by the message's
/// own reference, as a load numbers the items afresh, and never written down. A chat that's gone
/// takes its place with it.
@MainActor final class ReadingPlaces {
    static let shared = ReadingPlaces()

    /// How far from the newest a place is gone back to. Every item from there down is built at once
    /// (`TranscriptWindow`), so one further up opens at the newest rather than hold the chat.
    nonisolated static let furthest = 96

    private final class Place {
        let message: MessageRef
        let below: CGFloat

        init(message: MessageRef, below: CGFloat) {
            self.message = message
            self.below = below
        }
    }

    private let places = NSMapTable<AnyObject, Place>.weakToStrongObjects()

    func rested(_ rest: ReadingRest, in chat: AnyObject, items: [TranscriptItem]) {
        switch rest {
        case .end:
            places.removeObject(forKey: chat)
        case .message(let row, let below):
            guard let item = items.first(where: { $0.id == row }), let message = MessageRef(item) else { return }
            places.setObject(Place(message: message, below: below), forKey: chat)
        }
    }

    /// The row to go back to among `items`, and how far past its top; `nil` at the end, too far up,
    /// or with the message gone.
    func place(in chat: AnyObject, items: [TranscriptItem]) -> (row: Int, below: CGFloat)? {
        guard let place = places.object(forKey: chat), let row = place.message.itemID(in: items),
            let index = items.lastIndex(where: { $0.id == row }), items.count - index <= Self.furthest
        else { return nil }
        return (row, place.below)
    }
}

/// Where a conversation's messages stand in its content. Out of SwiftUI's sight: a scroll changes
/// none of it, and nothing is drawn from it.
@MainActor final class RowPlaces {
    var tops: [Int: CGFloat] = [:]

    /// The last message to start at or over `offset`, or the first of all.
    func place(at offset: CGFloat) -> (row: Int, below: CGFloat)? {
        let above = tops.filter { $0.value <= offset + 1 }.max { $0.value < $1.value }
        return (above ?? tops.min { $0.value < $1.value }).map { ($0.key, offset - $0.value) }
    }
}

#if os(iOS)
    /// Shows a message from its start. Equal while the conversation is: a new closure on every
    /// update would draw every message again.
    struct ShowMessageStart: Equatable {
        let tracker: ScrollTracker
        let show: (Int) -> Void

        func callAsFunction(_ item: Int) { show(item) }

        static func == (a: Self, b: Self) -> Bool { a.tracker === b.tracker }
    }

    extension EnvironmentValues {
        @Entry var rowPlaces: RowPlaces?
        @Entry var showMessageStart: ShowMessageStart?
    }

    /// Says where a message's row stands, and for the one a chat goes back to, where that puts the
    /// top of the screen: the opening takes it there as it does to a NEW line (`NewLineReport`).
    struct ReportsRowPlace: ViewModifier {
        /// `nil` for a row that isn't a message.
        let row: Int?
        /// How far past this row's top the chat was left; `nil` for the other rows.
        let resumesBelow: CGFloat?
        /// The transcript load: each measures the row to go back to afresh.
        let load: Int
        @Environment(\.rowPlaces) private var places
        @Environment(\.newLineReport) private var report

        func body(content: Content) -> some View {
            content.background {
                if let row, let places {
                    Color.clear
                        .onGeometryChange(for: CGFloat.self) {
                            $0.frame(in: .named(FoldReveal.space)).minY
                        } action: {
                            places.tops[row] = $0
                        }
                        .onDisappear { places.tops[row] = nil }
                }
                if let resumesBelow, let report {
                    Color.clear
                        .id(load)
                        .onGeometryChange(for: CGFloat.self) {
                            $0.frame(in: .named(FoldReveal.space)).minY
                        } action: {
                            report.laidOut($0 + resumesBelow + ConversationOpening.phoneGap)
                        }
                }
            }
        }
    }
#endif
