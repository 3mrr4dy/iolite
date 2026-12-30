import SwiftUI

/// The identity's own colours. What a view draws with is in `Theme`; these are what it's made from.
enum Brand {
    static let lilac: UInt32 = 0xBAACFF
    /// On lilac, 8.95:1.
    static let ink: UInt32 = 0x181425
    /// Lilac deep enough for white text on it, or for itself on a light page: 7.07:1.
    static let deep: UInt32 = 0x6046AC
    /// Io while the gateway is out of reach.
    static let away: UInt32 = 0x8E8A9A
}
