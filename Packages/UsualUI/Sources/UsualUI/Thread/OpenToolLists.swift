import SwiftUI

/// iPhone: the lists of tools you have open in a chat, by turn (`ReplyTools.id`). The line
/// a list opens from changes as a turn goes: the capsule, then a line under the reply. Kept here,
/// a list you opened stays open through that, and only your tap opens or closes one.
@MainActor @Observable final class OpenToolLists {
    private var open: Set<String> = []

    func isOpen(_ id: String) -> Bool { open.contains(id) }

    func toggle(_ id: String) {
        if open.remove(id) == nil { open.insert(id) }
    }
}

extension EnvironmentValues {
    /// `nil` outside a chat on iPhone.
    @Entry var openToolLists: OpenToolLists? = nil
}
