import HermesKit
import SwiftUI

/// The accounts of one MCP server, in its sheet: the other entries with its address, and adding one
/// more. Each is an app of its own to Hermes, with its own sign-in, tools and switch.
struct AppAccountsSection: View {
    let list: MCPServerList
    let server: MCPServer
    let agentName: String
    /// Shows another of its accounts in place of this one.
    let open: (MCPServer.ID) -> Void
    /// Opens the form for one more.
    let add: () -> Void

    var body: some View {
        let others = list.otherAccounts(of: server)
        let canAdd = MCPServerDraft(anotherAccountOf: server) != nil
        if canAdd || !others.isEmpty {
            Section {
                ForEach(others) { other in
                    Button {
                        open(other.id)
                    } label: {
                        row(other)
                    }
                    .buttonStyle(.clickable)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint(Text("Shows this account"))
                }
                if canAdd { Button("Add Another Account", action: add).formRowButton() }
            } header: {
                Text(others.isEmpty ? "Accounts" : "Other accounts")
            } footer: {
                if others.isEmpty {
                    Text("Another account has its own name and sign-in. This one stays as it is.")
                } else {
                    Text("Each has its own sign-in, tools and switch. Tell \(agentName) which one to use by its name.")
                }
            }
        }
    }

    private func row(_ other: MCPServer) -> some View {
        let status = AppStatus(server: other, list: list)
        return HStack(spacing: 10) {
            Text(other.name).foregroundStyle(Theme.ink).lineLimit(1, accessibility: 3)
            Spacer(minLength: 8)
            if let words = status.words {
                Text(words)
                    .clientFont(.subheadline)
                    .foregroundStyle(status.isProblem ? Theme.danger : Theme.secondaryInk)
            }
            RowChevron()
        }
        .contentShape(Rectangle())
    }
}
