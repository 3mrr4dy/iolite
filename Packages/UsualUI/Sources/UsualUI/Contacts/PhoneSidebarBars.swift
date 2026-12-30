#if os(iOS)
    import HermesKit
    import SwiftUI

    /// What's round the list in iPhone's sidebar: Search and the three ways of listing above it,
    /// Settings and New Session under your thumb. All of it is on the list's own paper, with nothing
    /// floating over a row.
    struct PhoneSidebarBars<Footer: View>: ViewModifier {
        @Binding var search: String
        @Binding var scope: PhoneSidebarScope
        /// Set to put the keyboard in Search once the sidebar has opened.
        @Binding var wantsSearch: Bool
        /// Whether a scope holds something new, for the dot by its name.
        let hasNews: (PhoneSidebarScope) -> Bool
        @ViewBuilder let footer: Footer

        @FocusState private var isSearching: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        func body(content: Content) -> some View {
            content
                .scrollDismissesKeyboard(.immediately)
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        field
                        // A search looks through all three.
                        if search.isEmpty {
                            PhoneScopeTabs(scope: $scope, hasNews: hasNews).padding(.top, 10)
                        }
                    }
                    .padding(.horizontal, PhonePage.margin)
                    .padding(.bottom, 4)
                    .background(Theme.window)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    // The keyboard has its place.
                    if !isSearching, search.isEmpty { footer.background(Theme.window) }
                }
                .task(id: wantsSearch) {
                    guard wantsSearch else { return }
                    // The drawer puts the keyboard away as it starts to open.
                    try? await Task.sleep(for: .milliseconds(reduceMotion ? 120 : 300))
                    guard !Task.isCancelled else { return }
                    isSearching = true
                    wantsSearch = false
                }
        }

        private var field: some View {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .scaledFont(size: 17, weight: .medium)
                    .foregroundStyle(isSearching ? Theme.ink : Theme.secondaryInk)
                    .accessibilityHidden(true)
                TextField("Search", text: $search)
                    .textInputTint()
                    .focused($isSearching)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .scaledFont(size: 17)
                    .foregroundStyle(Theme.ink)
                if isSearching || !search.isEmpty {
                    Button("Cancel") {
                        search = ""
                        isSearching = false
                    }
                    .buttonStyle(PhoneWordStyle())
                    .fixedSize()
                }
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
            .onTapGesture { isSearching = true }
            .overlay(alignment: .bottom) {
                PhoneRule()
                Rectangle()
                    .fill(Theme.primary)
                    .frame(height: 1.5)
                    .opacity(isSearching ? 1 : 0)
                    .animation(.easeOut(duration: 0.15), value: isSearching)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
    }

    /// Recent, Bots, Sessions: the sidebar's title and what chooses its list, in one line of type.
    private struct PhoneScopeTabs: View {
        @Binding var scope: PhoneSidebarScope
        let hasNews: (PhoneSidebarScope) -> Bool
        @Namespace private var line
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            HStack(spacing: 22) {
                ForEach(PhoneSidebarScope.allCases) { tab($0) }
                Spacer(minLength: 0)
            }
            // Only the line moves: the list under it changes at once.
            .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: scope)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Show"))
        }

        private func tab(_ tab: PhoneSidebarScope) -> some View {
            let isOn = tab == scope
            let isNew = !isOn && hasNews(tab)
            return Button {
                scope = tab
            } label: {
                Text(tab.title)
                    .scaledFont(size: 22, weight: .semibold, design: .serif)
                    .foregroundStyle(isOn ? Theme.ink : Theme.secondaryInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.vertical, 8)
                    .overlay(alignment: .bottom) {
                        if isOn {
                            Capsule()
                                .fill(Theme.primary)
                                .frame(height: 2.5)
                                .matchedGeometryEffect(id: "line", in: line)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if isNew { Circle().fill(Theme.primary).frame(width: 7, height: 7).offset(x: 8, y: 11) }
                    }
                    .frame(minHeight: 46)
            }
            .buttonStyle(.clickable)
            .sensoryFeedback(.selection, trigger: isOn) { _, isOn in isOn }
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .accessibilityValue(isNew ? Text("Something is unread") : Text(verbatim: ""))
            .accessibilityShowsLargeContentViewer { Text(tab.title) }
        }
    }

    /// The sidebar's foot: Settings, which says so when the gateway isn't there, and the one filled
    /// button.
    struct PhoneSidebarFooter: View {
        let model: AppModel
        let settings: () -> Void
        let newSession: () -> Void

        var body: some View {
            VStack(spacing: 0) {
                PhoneRule()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        settingsButton
                        Spacer(minLength: 0)
                        start
                    }
                    HStack(spacing: 8) {
                        Button(action: settings) {
                            Image(systemName: "gearshape")
                                .font(.title3)
                                .foregroundStyle(Theme.ink)
                                .frame(width: 48, height: 48)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.clickable)
                        .accessibilityLabel("Settings")
                        .accessibilityValue(Text(verbatim: model.phoneSettingsValue))
                        .accessibilityShowsLargeContentViewer { Label("Settings", systemImage: "gearshape") }
                        .contextMenu { PhoneSettingsMenu(model: model, settings: settings) }
                        Spacer(minLength: 0)
                        start
                    }
                }
                .padding(.horizontal, PhonePage.margin)
                .padding(.vertical, 10)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }

        private var start: some View {
            Button(action: newSession) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Image(systemName: "square.and.pencil")
                        Text("New Session")
                    }
                    Text("New Session").minimumScaleFactor(0.75)
                }
            }
            .buttonStyle(PhonePrimaryStyle())
            .accessibilityLabel("New Session")
        }

        private var settingsButton: some View {
            Button(action: settings) {
                HStack(spacing: 10) {
                    Image(systemName: "gearshape").scaledFont(size: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("Settings").scaledFont(size: 16, weight: .medium)
                            if model.worthDoingCount > 0 {
                                Text(verbatim: UnreadMarks.shown(model.worthDoingCount))
                                    .scaledFont(size: 15, weight: .bold)
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.primary)
                            }
                        }
                        if let trouble {
                            Text(trouble).scaledFont(size: 12, weight: .medium).foregroundStyle(model.link.dotColor)
                        }
                    }
                }
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.clickable)
            .contextMenu { PhoneSettingsMenu(model: model, settings: settings) }
            .accessibilityLabel(Text("Settings"))
            .accessibilityValue(Text(verbatim: model.phoneSettingsValue))
        }

        /// Connected says nothing: that's how it should be.
        private var trouble: LocalizedStringResource? {
            switch model.link {
            case .online: nil
            case .connecting: "Connecting…"
            case .offline: "Offline"
            }
        }
    }

    /// Settings held down: the connection in full, and what waits on you.
    struct PhoneSettingsMenu: View {
        let model: AppModel
        let settings: () -> Void

        var body: some View {
            Section(model.link.statusText) {
                if model.link.offersTryAgain {
                    Button("Try Again", systemImage: "arrow.clockwise") { model.reconnect() }
                }
                Button("Waiting on you", systemImage: "tray") { model.requestedWaiting = true }
                Button("Settings", systemImage: "gearshape", action: settings)
            }
        }
    }

    extension AppModel {
        /// "Connected", or "Connected, 1 thing worth doing" when the count shows. The quiet plugin
        /// update never makes the count appear.
        var phoneSettingsValue: String {
            let status = link.statusText
            let count = worthDoingCount
            guard count > 0 else { return status }
            let phrase = String(AttributedString(localized: "^[\(count) thing](inflect: true) worth doing").characters)
            return "\(status), \(phrase)"
        }
    }
#endif
