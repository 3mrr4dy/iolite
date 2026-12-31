import HermesKit
import SwiftUI

/// When a picture that couldn't be read is tried again: once the gateway is back, not only when
/// you press it. iOS cuts a read under way as you leave the app, and a chat shown from the cache at
/// launch asks for its pictures before there's a link.
struct PictureRetry: Equatable {
    /// Goes up for each new try.
    private(set) var attempt = 0
    private var failed = false
    /// How often the gateway came back, and how often it had when the last read started.
    private var returns = 0
    private var returnsAtStart = 0

    mutating func started() { returnsAtStart = returns }

    /// A read from before the gateway came back can fail well after it.
    mutating func finished(loaded: Bool) {
        failed = !loaded
        if failed, returns > returnsAtStart { attempt += 1 }
    }

    mutating func cameOnline() {
        returns += 1
        if failed { attempt += 1 }
    }
}

#if os(iOS)
    extension EnvironmentValues {
        @Entry var loadVisiblePicturesOnly = false
    }
#endif

/// Reads a picture as its row comes, and again after a failure once the gateway is back.
private struct PictureTask<Key: Equatable>: ViewModifier {
    let key: Key
    /// Whether the picture was read.
    let load: @MainActor () async -> Bool
    @Environment(\.gatewayOnline) private var isOnline
    @State private var retry = PictureRetry()
    #if os(iOS)
        /// The transcript stack measures every row, even pictures several screens above the opening
        /// position. Work starts on first sight, and the decoded image and its size stay after
        /// that. Other hosts may not have a scroll view.
        @Environment(\.loadVisiblePicturesOnly) private var deferUntilVisible
        @State private var seen = false
    #endif

    private struct Run: Equatable {
        let key: Key
        let attempt: Int
    }

    private var run: Run? {
        #if os(iOS)
            if deferUntilVisible, !seen { return nil }
        #endif
        return Run(key: key, attempt: retry.attempt)
    }

    func body(content: Content) -> some View {
        content
            #if os(iOS)
                .onScrollVisibilityChange(threshold: 0.01) { visible in
                    if visible && !seen { seen = true }
                }
            #endif
            .task(id: run) {
                guard run != nil else { return }
                retry.started()
                let loaded = await load()
                guard !Task.isCancelled else { return }
                retry.finished(loaded: loaded)
            }
            .onChange(of: isOnline) { _, online in
                if online { retry.cameOnline() }
            }
    }
}

extension View {
    /// `load` says whether the picture was read.
    func pictureTask<Key: Equatable>(id: Key, load: @escaping @MainActor () async -> Bool) -> some View {
        modifier(PictureTask(key: id, load: load))
    }
}
