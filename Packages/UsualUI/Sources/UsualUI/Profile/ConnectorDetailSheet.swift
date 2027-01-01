import HermesKit
import SwiftUI

/// One app's accounts, each with a sign-in and a name of its own, and the tools its provider offers.
struct ConnectorDetailSheet: View {
    let list: ConnectorList
    let agentName: String
    private let opened: ConnectorList.Connector

    @Environment(\.dismiss) private var dismiss
    @Environment(\.gatewayOnline) private var isOnline
    @State private var naming: ConnectorAccountsSection.Naming?

    init(list: ConnectorList, connector: ConnectorList.Connector, agentName: String) {
        self.list = list
        self.opened = connector
        self.agentName = agentName
    }

    /// The app as the list has it now.
    private var connector: ConnectorList.Connector {
        list.connectors.first { $0.id == opened.id } ?? opened
    }

    var body: some View {
        SheetForm(
            title: Text(connector.name), action: SheetAction(title: "Done", isDefault: naming == nil) { dismiss() }
        ) {
            Form {
                Section { header }
                if connector.isYours || !connector.accounts.isEmpty {
                    ConnectorAccountsSection(
                        list: list, connector: connector, agentName: agentName, naming: $naming)
                }
                if list.messageID == connector.id {
                    if let problem = list.problem { Section { ProblemNote(problem) } }
                    if let notice = list.notice {
                        Section { Text(notice).foregroundStyle(Theme.secondaryInk) }
                    }
                }
                ConnectorToolsSection(list: list, connector: connector, isOnline: isOnline)
            }
        }
        #if os(macOS)
            .sheetFrame(width: 480, height: 560)
        #endif
        // Signing in clears the catalog, so it's read again.
        .task(id: Load(isOnline: isOnline, isMissing: list.catalogs[connector.id] == nil)) {
            guard isOnline, list.catalogs[connector.id] == nil else { return }
            // Its own task: starting it changes what this one waits on, which would cancel it.
            let connector = connector
            await Task { await list.loadTools(of: connector) }.value
        }
    }

    private struct Load: Equatable {
        let isOnline: Bool
        let isMissing: Bool
    }

    /// Each account's row has its own sign-in.
    private var hasRows: Bool { !connector.accounts.isEmpty }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                if let summary = connector.summary {
                    Text(summary).foregroundStyle(Theme.ink)
                }
                let status = ConnectorStatus(connector: connector, list: list, leavesOutSignIns: hasRows)
                if let words = status.words, words != connector.summary {
                    Text(words)
                        .clientFont(.subheadline)
                        .foregroundStyle(status.isProblem ? Theme.danger : Theme.secondaryInk)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if !hasRows { ConnectorAction(connector: connector, list: list) }
        }
    }
}

/// What the provider offers, by what it does to your things.
private struct ConnectorToolsSection: View {
    let list: ConnectorList
    let connector: ConnectorList.Connector
    let isOnline: Bool

    @State private var query = ""
    @State private var showsAll = false
    private static let shownAtFirst = 6

    var body: some View {
        Section {
            switch list.catalogs[connector.id] {
            case .loading: RowsLoading()
            case .failed(let message):
                ReloadNote(title: "Couldn’t load its tools", message: message) {
                    await list.loadTools(of: connector, fresh: true)
                }
            case .ready(let tools, let isStale): rows(tools, isStale: isStale)
            case nil:
                Text(isOnline ? "Loading its tools…" : "Its tools load when the gateway is back online.")
                    .foregroundStyle(Theme.secondaryInk)
            }
        } header: {
            Text("Tools")
        } footer: {
            Text("What the provider offers. Each account decides which of them it allows.")
        }
    }

    @ViewBuilder private func rows(_ tools: [ConnectorTool], isStale: Bool) -> some View {
        if isStale {
            HStack {
                Text("This list was saved earlier and may be out of date.").foregroundStyle(Theme.secondaryInk)
                Spacer(minLength: 8)
                Button("Refresh") { Task { await list.loadTools(of: connector, fresh: true) } }
                    .buttonStyle(.clickable(.bordered)).controlSize(.small).disabled(!isOnline)
            }
        }
        if tools.isEmpty { Text("The provider lists no tools.").foregroundStyle(Theme.secondaryInk) }
        if tools.count > Self.shownAtFirst {
            VaultTextField(title: "Search tools", text: $query, isLiteral: true).formRowField()
        }
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let found = tools.filter {
            words.isEmpty || $0.name.localizedStandardContains(words) || $0.id.localizedStandardContains(words)
                || ($0.summary?.localizedStandardContains(words) ?? false)
        }
        let ordered = ConnectorTool.Effect.allCases.flatMap { effect in found.filter { $0.effect == effect } }
        let shown = showsAll || !words.isEmpty ? ordered : Array(ordered.prefix(Self.shownAtFirst))
        ForEach(ConnectorTool.Effect.allCases, id: \.self) { effect in
            let group = shown.filter { $0.effect == effect }
            if !group.isEmpty {
                Text(Self.title(effect))
                    .clientFont(.subheadline)
                    .foregroundStyle(Theme.secondaryInk)
                    .accessibilityAddTraits(.isHeader)
                ForEach(group) { ToolLabel(tool: $0) }
            }
        }
        if !tools.isEmpty, found.isEmpty {
            Text("No tools match “\(words)”.").foregroundStyle(Theme.secondaryInk)
        }
        if shown.count < found.count {
            Button("Show All \(found.count) Tools") { showsAll = true }.formRowButton()
        }
    }

    private static func title(_ effect: ConnectorTool.Effect) -> LocalizedStringKey {
        switch effect {
        case .read: "Reads only"
        case .write: "Can change things"
        case .destructive: "Can delete or overwrite"
        case .unclassified: "Not said what it does"
        }
    }

    private struct ToolLabel: View {
        let tool: ConnectorTool

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(tool.name).foregroundStyle(Theme.ink)
                    if tool.isDeprecated {
                        Text("Being retired").clientFont(.subheadline).foregroundStyle(Theme.secondaryInk)
                    }
                }
                if let summary = tool.summary {
                    Text(summary).clientFont(.subheadline).foregroundStyle(Theme.secondaryInk).lineLimit(3)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}
