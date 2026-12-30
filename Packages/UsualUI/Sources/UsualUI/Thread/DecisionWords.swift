import Foundation
import HermesKit

/// When a tap may answer a request. Answering one brings the next up under the same finger, so
/// the second tap of a double tap would answer a request nobody has read.
struct AnswerPace {
    static let pause = Duration.milliseconds(600)
    /// iPhone's, for every request on screen: the one that moves up can be another card's.
    @MainActor static var shared = AnswerPace()

    private var last: ContinuousClock.Instant?

    /// Whether a tap at `now` counts, for answers on screen since `shownAt`. One that does starts
    /// the pause again.
    mutating func accepts(shownAt: ContinuousClock.Instant?, now: ContinuousClock.Instant = .now) -> Bool {
        guard let shownAt, now - shownAt >= Self.pause else { return false }
        if let last, now - last < Self.pause { return false }
        last = now
        return true
    }
}

/// iPhone's words for an approval, where the card asks a question and each answer says how far it
/// goes.
enum DecisionWords {
    static func question(_ kind: ApprovalPrompt.Kind, agentName: String) -> String {
        let name = isolated(agentName)
        return switch kind {
        case .command: String(localized: "Let \(name) run a command?")
        case .folder(readWrite: false): String(localized: "Let \(name) read a folder?")
        case .folder(readWrite: true): String(localized: "Let \(name) read and change a folder?")
        case .site: String(localized: "Let \(name) reach a site?")
        }
    }

    /// Under the answer's own name, on its button.
    static func reach(_ choice: ApprovalPrompt.Choice, _ kind: ApprovalPrompt.Kind) -> String {
        switch (choice, kind) {
        case (.once, .command): String(localized: "This time only")
        case (.once, _): String(localized: "Until the sandbox is off")
        case (.session, _): String(localized: "In this chat")
        case (.always, _): String(localized: "From now on")
        case (.deny, _): String(localized: "Skips it")
        }
    }

    /// The line that opens the whole request, by what's behind it; `nil` when the card already
    /// shows everything there is.
    static func details(_ kind: ApprovalPrompt.Kind, showsCommand: Bool, hasMoreChoices: Bool) -> String? {
        switch (kind, hasMoreChoices) {
        case (.command, true):
            showsCommand
                ? String(localized: "Whole Command and More Choices")
                : String(localized: "Show Command and More Choices")
        case (.command, false):
            showsCommand ? String(localized: "Show Whole Command") : String(localized: "Show Command")
        case (_, true): String(localized: "More Choices")
        case (_, false): nil
        }
    }

    /// A name written right to left, kept from turning the English sentence round it.
    static func isolated(_ name: String) -> String {
        TextDirection.hasRightToLeft(name) ? "\u{2068}\(name)\u{2069}" : name
    }
}
