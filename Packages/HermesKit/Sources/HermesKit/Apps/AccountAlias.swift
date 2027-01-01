import Foundation

/// The name an account of an app goes by, to you and to a Bot. Hermes takes only plain lowercase ones.
public enum AccountAlias {
    static let maxLength = 32

    /// What's typed, closer to a name Hermes takes: lowercase, with hyphens for spaces.
    public static func suggestion(_ text: String) -> String {
        text.lowercased().replacing(/[\s_]+/, with: "-")
    }

    /// Why Hermes would refuse `alias` for an account among `others`; `nil` when it takes it.
    public static func problem(_ alias: String, others: [ConnectorAccount] = []) -> String? {
        if alias.isEmpty { return String(localized: "Give the account a name.") }
        if alias.count > maxLength { return String(localized: "Use at most \(maxLength) characters.") }
        if alias.wholeMatch(of: /[a-z0-9][a-z0-9-]*/) == nil {
            return String(
                localized: "Use English letters, numbers and hyphens, starting with a letter or number.")
        }
        // Hermes finds an account without a name by its label, so that one counts as taken too.
        if others.contains(where: { $0.title?.lowercased() == alias }) {
            return String(localized: "Another account is already called “\(alias)”.")
        }
        return nil
    }
}
