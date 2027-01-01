import HermesKit
import SwiftUI

/// An app's accounts, in its sheet: adding another, and changing or removing each on its own, never
/// all at once.
struct ConnectorAccountsSection: View {
    /// The name being typed.
    enum Naming: Equatable {
        case another
        case renaming(ConnectorAccount.ID)
    }

    let list: ConnectorList
    let connector: ConnectorList.Connector
    let agentName: String
    @Binding var naming: Naming?

    @Environment(\.gatewayOnline) private var isOnline
    /// The account a question is about: changing its sign-in, or else disconnecting it.
    @State private var asked: ConnectorAccount.ID?
    @State private var changes = false
    /// The sign-in whose page is open.
    @State private var opened: ConnectorList.SignInTarget?
    private var page = SignInPage()

    init(
        list: ConnectorList, connector: ConnectorList.Connector, agentName: String, naming: Binding<Naming?>
    ) {
        self.list = list
        self.connector = connector
        self.agentName = agentName
        _naming = naming
    }

    private var accounts: [ConnectorAccount] { connector.accounts }
    private var isChanging: Bool { list.changing.contains(connector.id) }
    private var signIns: [ConnectorList.SignIn] { list.signIns(of: connector) }

    var body: some View {
        Section {
            if accounts.isEmpty {
                Text("Hermes didn’t list its accounts, so they can’t be added to or changed one by one here.")
                    .foregroundStyle(Theme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Check Again") { Task { await list.refresh() } }
                    .formRowButton()
                    .disabled(!isOnline)
            } else {
                ForEach(accounts) { account in
                    if naming == .renaming(account.id) { rename(account) } else { row(account) }
                }
                another
            }
        } header: {
            // On one view: on the section, it would be each row's.
            Text("Accounts").onChange(of: isPageOver) { if isPageOver { closePage() } }
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let choosing { choosing }
                Text("Accounts belong to your Nous Portal. Disconnecting one takes it from every Bot that uses it.")
            }
        }
    }

    // MARK: - One account

    private func row(_ account: ConnectorAccount) -> some View {
        let signIn = signIns.first { $0.target == .again(account.id) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(account)).foregroundStyle(Theme.ink).lineLimit(1, accessibility: 3)
                    if account.alias != nil, let label = account.label, label != account.alias {
                        Text(label).clientFont(.subheadline).foregroundStyle(Theme.secondaryInk)
                    }
                    if !account.isActive {
                        Text(problem(account))
                            .clientFont(.subheadline)
                            .foregroundStyle(Theme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                if signIn?.isUnderWay != true {
                    Group {
                        if !account.isActive {
                            Button("Sign In") { self.signIn(to: .again(account.id)) }
                                .buttonStyle(.inkProminent)
                                .controlSize(.small)
                                .accessibilityLabel(Text("Sign in again to \(title(account))"))
                        }
                        more(account)
                    }
                    .disabled(isChanging || !isOnline)
                }
            }
            if let signIn { progress(signIn) }
        }
        .confirmationDialog(
            questionTitle(account), isPresented: asks(about: account), titleVisibility: .visible
        ) {
            if changes {
                Button("Change Sign-In") { self.signIn(to: .again(account.id)) }
            } else {
                Button("Disconnect", role: .destructive) { Task { await list.remove(account, of: connector) } }
            }
        } message: {
            Text([questionMessage, othersStay].compactMap(\.self).joined(separator: " "))
        }
    }

    private func more(_ account: ConnectorAccount) -> some View {
        Menu {
            Button(account.alias == nil ? "Name" : "Rename", systemImage: "pencil") {
                naming = .renaming(account.id)
            }
            if account.isActive {
                // Replacing a sign-in that works is worth a question; mending a broken one isn't.
                Button("Change Sign-In", systemImage: "person.crop.circle") { ask(account, changes: true) }
            }
            Button("Disconnect", systemImage: "trash", role: .destructive) { ask(account, changes: false) }
        } label: {
            Label("More for \(title(account))", systemImage: "ellipsis")
                #if os(iOS)
                    .frame(minWidth: 44, minHeight: 32)
                    .contentShape(Rectangle())
                #endif
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .rowIconButton()
        .fixedSize()
    }

    private func rename(_ account: ConnectorAccount) -> some View {
        AccountNameField(
            start: account.alias ?? "", verb: "Save", isBusy: isChanging,
            others: accounts.filter { $0.id != account.id },
            save: { alias in
                guard alias != account.alias else { return naming = nil }
                // What you typed stays until Hermes confirms it.
                Task {
                    if await list.rename(account, of: connector, to: alias), naming == .renaming(account.id) {
                        naming = nil
                    }
                }
            },
            cancel: { naming = nil })
    }

    // MARK: - Another

    @ViewBuilder private var another: some View {
        let adding = signIns.compactMap { signIn -> (signIn: ConnectorList.SignIn, alias: String)? in
            guard case .another(let alias) = signIn.target else { return nil }
            return (signIn, alias)
        }.first
        if connector.takesSeveral == false {
            Text("\(connector.name) takes one account here.").foregroundStyle(Theme.secondaryInk)
        } else {
            if let adding {
                VStack(alignment: .leading, spacing: 8) {
                    Text(adding.alias).foregroundStyle(Theme.ink)
                    progress(adding.signIn)
                }
            }
            if naming == .another {
                VStack(alignment: .leading, spacing: 10) {
                    Text(
                        """
                        Name the new account, then sign in on \(connector.name)’s page. If the page is already \
                        signed in to another account, switch there first.
                        """
                    )
                    .clientFont(.subheadline)
                    .foregroundStyle(Theme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                    AccountNameField(
                        start: adding?.alias ?? "", verb: "Sign In", others: accounts,
                        save: { alias in
                            naming = nil
                            signIn(to: .another(alias))
                        },
                        cancel: { naming = nil })
                }
            } else if adding?.signIn.isUnderWay != true {
                Button("Add Another Account") { naming = .another }
                    .formRowButton()
                    .disabled(!isOnline || isChanging)
            }
        }
    }

    // MARK: - Signing in

    private func signIn(to target: ConnectorList.SignInTarget) {
        Task {
            await list.signIn(to: target, of: connector) { url in
                opened = target
                page.open(url)
            }
        }
    }

    /// Where a sign-in is, with Stop, or why it didn't finish.
    private func progress(_ signIn: ConnectorList.SignIn) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(ConnectorStatus.words(signIn.state))
                .clientFont(.subheadline)
                .foregroundStyle(signIn.isUnderWay ? Theme.secondaryInk : Theme.danger)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if signIn.state != .checking {
                Button(signIn.isUnderWay ? "Stop" : "Dismiss") { Task { await list.cancel(signIn) } }
                    .buttonStyle(.clickable(.bordered))
                    .controlSize(.small)
            }
        }
    }

    /// The page that's open has nothing left to do: Hermes reported, or you stopped.
    private var isPageOver: Bool {
        guard let opened else { return false }
        return signIns.first { $0.target == opened }?.state != .waiting
    }

    private func closePage() {
        opened = nil
        page.close()
    }

    // MARK: - Words

    private func ask(_ account: ConnectorAccount, changes: Bool) {
        self.changes = changes
        asked = account.id
    }

    private func asks(about account: ConnectorAccount) -> Binding<Bool> {
        Binding(get: { asked == account.id }, set: { if !$0, asked == account.id { asked = nil } })
    }

    private func questionTitle(_ account: ConnectorAccount) -> Text {
        changes ? Text("Change the sign-in of \(title(account))?") : Text("Disconnect \(title(account))?")
    }

    private var questionMessage: String {
        guard changes else {
            return String(
                localized: "This account is removed from your Nous Portal, so every Bot that uses it loses it.")
        }
        return String(
            localized: """
                It works now. The account you choose on \(connector.name)’s page takes its place for every \
                Bot that uses it. To keep both, add another account instead.
                """)
    }

    private var othersStay: String? {
        accounts.count > 1 ? String(localized: "Your other \(connector.name) accounts stay.") : nil
    }

    private func problem(_ account: ConnectorAccount) -> String {
        if account.isUnfinished { return String(localized: "Sign-in not finished") }
        return account.statusReason ?? String(localized: "Needs signing in again")
    }

    /// With several accounts, how the Bot is told which to use: Hermes has no setting for it.
    private var choosing: Text? {
        let working = accounts.filter(\.isActive)
        guard working.count > 1 else { return nil }
        let newest = working.first(where: \.isNewest).map(title)
        guard working.allSatisfy({ $0.alias != nil }) else {
            return Text("Give each account a name, so you can tell \(agentName) which one to use.")
        }
        guard let newest else { return Text("Tell \(agentName) which account to use by its name.") }
        return Text("Tell \(agentName) which account to use by its name. Otherwise Hermes may use \(newest).")
    }

    /// The Portal's ID means nothing to you, so one without a name goes by its place in the list.
    private func title(_ account: ConnectorAccount) -> String {
        if let title = account.title { return title }
        let place = (accounts.firstIndex { $0.id == account.id } ?? 0) + 1
        return String(localized: "Account \(place)")
    }
}

/// Naming an account, to rename it or add one. Hermes takes only plain lowercase names, so it says
/// so as you type.
struct AccountNameField: View {
    let verb: LocalizedStringKey
    let isBusy: Bool
    /// The app's other accounts, whose names are taken.
    let others: [ConnectorAccount]
    let save: (String) -> Void
    let cancel: () -> Void
    @State private var name: String
    @FocusState private var isFocused: Bool

    init(
        start: String, verb: LocalizedStringKey, isBusy: Bool = false, others: [ConnectorAccount],
        save: @escaping (String) -> Void, cancel: @escaping () -> Void
    ) {
        _name = State(initialValue: start)
        self.verb = verb
        self.isBusy = isBusy
        self.others = others
        self.save = save
        self.cancel = cancel
    }

    private var alias: String {
        var alias = AccountAlias.suggestion(name.trimmingCharacters(in: .whitespacesAndNewlines))
        while alias.hasSuffix("-") { alias.removeLast() }
        return alias
    }

    private var problem: String? { AccountAlias.problem(alias, others: others) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VaultTextField(title: "Account name, like work", text: $name, isLiteral: true)
                .formRowField()
                .focused($isFocused)
                .onSubmit(submit)
            Text(name.isEmpty ? hint : problem ?? hint)
                .clientFont(.subheadline)
                .foregroundStyle(name.isEmpty || problem == nil ? Theme.secondaryInk : Theme.danger)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if isBusy { ProgressView().controlSize(.small).accessibilityLabel(Text("Saving")) }
                Button("Cancel", action: cancel).buttonStyle(.clickable(.bordered))
                Button(verb, action: submit)
                    .buttonStyle(.inkProminent)
                    .disabled(problem != nil)
            }
            .controlSize(.small)
            .disabled(isBusy)
        }
        .onAppear { isFocused = true }
    }

    /// The name as Hermes will have it, when that isn't what's typed.
    private var hint: String {
        guard !name.isEmpty, problem == nil, alias != name else {
            return String(localized: "English letters, numbers and hyphens.")
        }
        return String(localized: "Saved as “\(alias)”.")
    }

    private func submit() {
        guard !isBusy, problem == nil else { return }
        save(alias)
    }
}
