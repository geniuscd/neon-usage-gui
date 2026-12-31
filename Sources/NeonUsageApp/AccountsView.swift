import NeonUsageCore
import SwiftUI

/// The two windows of the app. Only one is on screen at a time.
enum WindowID {
    static let accounts = "accounts"
    static let dashboard = "dashboard"
}

/// The launcher window: the app and its shortcuts on the left, your accounts on the right.
struct AccountsView: View {
    /// The area the launcher lays out in. The window adds its hidden title bar on top,
    /// which the two panes fill as well.
    static let size = CGSize(width: 760, height: 450)
    /// What that comes to on screen, for screenshots.
    static let windowSize = CGSize(width: 760, height: 478)

    @State private var isAdding = false

    var body: some View {
        HStack(spacing: 0) {
            LauncherSidePane(isAdding: $isAdding)
                .frame(width: 262)
            AccountPicker(isAdding: $isAdding)
        }
        .sheet(isPresented: $isAdding) {
            AddAccountSheet(opensAfterAdding: true)
        }
    }
}

// MARK: - Left pane

private struct LauncherSidePane: View {
    @Environment(AppModel.self) private var model
    @Binding var isAdding: Bool

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Image(nsImage: AppIcon.image)
                .resizable()
                .interpolation(.high)
                .frame(width: 108, height: 108)
                .accessibilityHidden(true)
            Text("Welcome to Neon Usage")
                .font(.title2.weight(.light))
                .foregroundStyle(Theme.ink)
                .padding(.top, 10)
                .accessibilityAddTraits(.isHeader)
            Text("Version \(NeonUsageVersion.current)")
                .font(.callout)
                .foregroundStyle(Theme.secondaryInk)
                .padding(.top, 8)
            HStack(spacing: 16) {
                IconLink(title: "Source code on GitHub", systemImage: "chevron.left.forwardslash.chevron.right",
                         address: NeonUsageVersion.repositoryURL)
                IconLink(title: "Neon Console", systemImage: "globe", address: "https://console.neon.tech")
                IconLink(title: "Neon documentation", systemImage: "book", address: "https://neon.com/docs")
            }
            .padding(.top, 10)

            Spacer(minLength: 0)
            HStack(alignment: .top, spacing: 6) {
                Button { isAdding = true } label: {
                    LauncherActionLabel(title: "Add Account", systemImage: "person.crop.circle.badge.plus")
                }
                Button { model.loadDemo() } label: {
                    LauncherActionLabel(title: "Sample Data", systemImage: "chart.xyaxis.line")
                }
                SettingsLink {
                    LauncherActionLabel(title: "Settings", systemImage: "gearshape")
                }
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)

            Text("Not affiliated with Neon")
                .font(.caption)
                .foregroundStyle(Theme.secondaryInk)
                .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.launcherSide)
    }
}

private struct LauncherActionLabel: View {
    let title: String
    let systemImage: String
    @ScaledMetric(relativeTo: .title) private var iconSize = 30.0

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Theme.series[0])
                .frame(height: 38)
            Text(title)
                .font(.callout)
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
        }
        .frame(width: 78)
        .contentShape(.rect)
    }
}

private struct IconLink: View {
    let title: String
    let systemImage: String
    let address: String

    var body: some View {
        if let url = URL(string: address) {
            Link(destination: url) {
                Image(systemName: systemImage)
                    .foregroundStyle(Theme.secondaryInk)
            }
            .help(title)
            .accessibilityLabel(title)
        }
    }
}

// MARK: - Right pane

/// The searchable list of accounts. Double-click or Return opens one.
private struct AccountPicker: View {
    @Environment(AppModel.self) private var model
    @Binding var isAdding: Bool

    @State private var search = ""
    @State private var selection: UUID?
    @State private var accountToDelete: Account?
    @State private var accountToRename: Account?
    @FocusState private var isSearching: Bool

    private var selected: Account? {
        model.settings.accounts.first { $0.id == selection }
    }

    private func matches(in accounts: [Account]) -> [Account] {
        let wanted = search.trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty else { return accounts }
        return accounts.filter { account in
            [account.name, account.owner ?? "", account.cliProfile ?? ""]
                .contains { $0.localizedCaseInsensitiveContains(wanted) }
        }
    }

    var body: some View {
        let accounts = model.settings.accounts
        let matches = matches(in: accounts)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button("Add Account", systemImage: "plus") { isAdding = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Add an account")
                SearchField(text: $search, isFocused: $isSearching)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 6)

            if accounts.isEmpty {
                ContentUnavailableView {
                    Label("No Accounts Yet", systemImage: "person.crop.circle.badge.plus")
                } description: {
                    Text("Add a Neon account to see what its projects consume.")
                } actions: {
                    Button("Add Account…") { isAdding = true }
                }
                .frame(maxHeight: .infinity)
            } else if matches.isEmpty {
                ContentUnavailableView.search(text: search)
                    .frame(maxHeight: .infinity)
            } else {
                List(matches, selection: $selection) { account in
                    AccountPickerRow(account: account, isLastUsed: account.id == model.settings.currentAccountID)
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                // Double-click and Return open; right-click offers the rest.
                .contextMenu(forSelectionType: UUID.self) { ids in
                    if let account = accounts.first(where: { ids.contains($0.id) }) {
                        Button("Open") { open(account) }
                        Button("Rename…") { accountToRename = account }
                        Divider()
                        Button("Delete…", role: .destructive) { accountToDelete = account }
                    }
                } primaryAction: { ids in
                    if let account = accounts.first(where: { ids.contains($0.id) }) { open(account) }
                }
                .onDeleteCommand { accountToDelete = selected }
            }

            if !accounts.isEmpty {
                Divider()
                HStack(spacing: 12) {
                    Button("Rename", systemImage: "pencil") { accountToRename = selected }
                        .help("Rename the selected account")
                    Button("Delete", systemImage: "trash") { accountToDelete = selected }
                        .help("Delete the selected account")
                    Spacer()
                    Button("Open") {
                        if let selected { open(selected) }
                    }
                    .keyboardShortcut(.defaultAction)
                }
                .labelStyle(.iconOnly)
                .disabled(selected == nil)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.surface)
        .background {
            // ⌘F has no menu item in this window, so an invisible button carries it.
            Button("Search Accounts") { isSearching = true }
                .keyboardShortcut("f")
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .confirmationDialog("Delete this account?", item: $accountToDelete) { account in
            Button("Delete \(account.name)", role: .destructive) { model.delete(account) }
        } message: { account in
            Text(account.deletionNote)
        }
        .sheet(item: $accountToRename) { account in
            RenameAccountSheet(account: account)
        }
        .onAppear {
            // Return opens the account used last, without reaching for the mouse.
            if selected == nil { selection = model.settings.currentAccountID ?? accounts.first?.id }
        }
    }

    private func open(_ account: Account) {
        Task { await model.open(account) }
    }
}

private struct AccountPickerRow: View {
    let account: Account
    let isLastUsed: Bool
    /// `.increased` while the row is the highlighted selection.
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        HStack(spacing: 10) {
            AccountAvatar(account: account)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(account.name)
                        .lineLimit(1)
                    Text("(\(account.kindLabel))")
                        // Green reads on the plain row; on the selection colour it would not.
                        .foregroundStyle(prominence == .increased ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.good))
                        .lineLimit(1)
                        .fixedSize()
                }
                Text(account.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if isLastUsed {
                Text("Last used")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

/// A coloured disc with the account's initials. The colour belongs to the account,
/// so it stays the same wherever the account is listed and whatever its position.
struct AccountAvatar: View {
    let account: Account
    var diameter: CGFloat = 30

    var body: some View {
        Text(account.initials)
            .font(.system(size: diameter * 0.4, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: diameter, height: diameter)
            .background(Theme.avatarColor(for: account.id), in: .circle)
            .accessibilityHidden(true)
    }
}

private struct SearchField: View {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.secondaryInk)
                .accessibilityHidden(true)
            TextField("Search accounts", text: $text, prompt: Text("Search for account… (⌘F)"))
                .textFieldStyle(.plain)
                .focused(isFocused)
            if !text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.secondaryInk)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Theme.plane, in: .rect(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.border) }
    }
}

private extension Account {
    var kindLabel: String { kind == .apiKey ? "API key" : "Neon CLI" }

    /// The second line of a row: who the sign-in belongs to, and the CLI profile if it is not the default one.
    var detail: String {
        var parts: [String] = []
        if kind == .neonCLI, let cliProfile, cliProfile != Account.defaultCLIProfile {
            parts.append("Profile \(cliProfile)")
        }
        if let owner, !owner.isEmpty { parts.append(owner) }
        return parts.isEmpty ? "Added \(addedAt.formatted(date: .abbreviated, time: .omitted))" : parts.joined(separator: " : ")
    }

    var initials: String {
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(2)
        let letters = words.compactMap(\.first).map(String.init).joined().uppercased()
        return letters.isEmpty ? "?" : letters
    }
}

extension Account {
    /// What deleting this account does and does not do, for the confirmation.
    var deletionNote: String {
        kind == .apiKey
            ? "The API key of \(name) is removed from your Keychain. "
                + "It stays valid at Neon until you revoke it in the Neon Console."
            : "\(name) is removed from this list. The neon CLI itself stays signed in."
    }
}

// MARK: - The list

/// The saved accounts, each with its actions. Used on the first screen and in Settings.
struct AccountList: View {
    @Environment(AppModel.self) private var model
    let accounts: [Account]
    let currentID: UUID?
    /// The first screen opens accounts; Settings only manages them.
    let showsOpen: Bool

    @State private var accountToDelete: Account?
    @State private var accountToRename: Account?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(accounts) { account in
                if account.id != accounts.first?.id {
                    Divider()
                }
                AccountRow(
                    account: account,
                    isCurrent: account.id == currentID,
                    isOpen: account.id == model.account?.id,
                    showsOpen: showsOpen,
                    accountToDelete: $accountToDelete,
                    accountToRename: $accountToRename
                )
            }
        }
        .confirmationDialog("Delete this account?", item: $accountToDelete) { account in
            Button("Delete \(account.name)", role: .destructive) { model.delete(account) }
        } message: { account in
            Text(account.deletionNote)
        }
        .sheet(item: $accountToRename) { account in
            RenameAccountSheet(account: account)
        }
    }
}

private struct AccountRow: View {
    @Environment(AppModel.self) private var model
    let account: Account
    /// The account used most recently.
    let isCurrent: Bool
    /// The account whose dashboard is on screen right now.
    let isOpen: Bool
    let showsOpen: Bool
    @Binding var accountToDelete: Account?
    @Binding var accountToRename: Account?

    var body: some View {
        HStack(spacing: 12) {
            AccountAvatar(account: account, diameter: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(account.name)
                        .font(.headline)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    if isOpen || isCurrent {
                        Text(isOpen ? "Open" : "Last used")
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryInk)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Theme.plane, in: .capsule)
                    }
                }
                Text(account.summary)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            Button("Rename", systemImage: "pencil") { accountToRename = account }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Rename \(account.name)")
            Button("Delete", systemImage: "trash", role: .destructive) { accountToDelete = account }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Delete \(account.name)")
            if showsOpen {
                if isCurrent {
                    openButton.buttonStyle(.borderedProminent)
                } else {
                    openButton.buttonStyle(.bordered)
                }
            }
        }
        .padding(.vertical, 10)
        .contextMenu {
            if showsOpen {
                Button("Open") { Task { await model.open(account) } }
            }
            Button("Rename…") { accountToRename = account }
            Divider()
            Button("Delete…", role: .destructive) { accountToDelete = account }
        }
    }

    private var openButton: some View {
        Button("Open") { Task { await model.open(account) } }
            .accessibilityLabel("Open \(account.name)")
    }
}

// MARK: - Adding

/// The add form in a sheet. It closes itself, as a sheet should.
struct AddAccountSheet: View {
    let opensAfterAdding: Bool
    var startingWith = AddAccountForm.Method.apiKey

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add an Account")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            AddAccountForm(opensAfterAdding: opensAfterAdding, showsCancel: true, startingWith: startingWith)
        }
        .padding(20)
        .frame(width: 480)
    }
}

/// Name, sign-in method and credential of a new account. The credential is tried
/// against Neon before the account is saved, so only working accounts reach the list.
struct AddAccountForm: View {
    enum Method: String, CaseIterable {
        case apiKey = "API Key"
        case neonCLI = "Neon CLI"
    }

    /// What is known about the official `neon` CLI on this Mac.
    private enum CLIStatus: Equatable {
        case unknown
        case missing
        case found([NeonCLIProfile])
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// True on the first screen, where adding an account means wanting to see it.
    let opensAfterAdding: Bool
    /// True inside a sheet, which needs a Cancel button and closes when the account is added.
    let showsCancel: Bool

    @State private var method: Method
    @State private var name = ""
    @State private var key = ""
    @State private var profile = Account.defaultCLIProfile
    @State private var cli = CLIStatus.unknown
    @State private var problem: String?
    @State private var isWorking = false

    init(opensAfterAdding: Bool, showsCancel: Bool, startingWith method: Method = .apiKey) {
        self.opensAfterAdding = opensAfterAdding
        self.showsCancel = showsCancel
        // A one-time seed: after that the segmented control owns the choice.
        _method = State(initialValue: method)
    }

    private var canAdd: Bool {
        guard !isWorking else { return false }
        switch method {
        case .apiKey: return key.trimmingCharacters(in: .whitespacesAndNewlines).count >= 20
        case .neonCLI: if case .found = cli { return true } else { return false }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Sign in with", selection: $method) {
                ForEach(Method.allCases, id: \.self) { method in
                    Text(method.rawValue).tag(method)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Field(label: "Name") {
                TextField("Name", text: $name, prompt: Text("Optional, for example Work"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
            }

            switch method {
            case .apiKey:
                Field(label: "API key") {
                    SecureField("API key", text: $key, prompt: Text("napi_…"))
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(add)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Create a personal key in the Neon Console. It is checked with Neon, "
                        + "then kept in your macOS Keychain, never in a file.")
                        .font(.callout)
                        .foregroundStyle(Theme.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                    if let url = URL(string: APIKeyCheck.consoleURL) {
                        Link("Open the API keys page in the Neon Console", destination: url)
                            .font(.callout)
                    }
                }
            case .neonCLI:
                cliSection
            }

            if let problem {
                Banner(icon: "exclamationmark.triangle.fill", tint: Theme.critical, text: problem)
            }

            HStack(spacing: 10) {
                Spacer()
                if isWorking { ProgressView().controlSize(.small) }
                if showsCancel {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                Button("Add Account", action: add)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canAdd)
            }
        }
        // Looking for the CLI starts a shell, so it waits until this method is chosen.
        .task(id: method) {
            if method == .neonCLI, cli == .unknown { await lookForCLI() }
        }
    }

    @ViewBuilder
    private var cliSection: some View {
        switch cli {
        case .unknown:
            ProgressView("Looking for the neon CLI…")
                .controlSize(.small)
        case .missing:
            VStack(alignment: .leading, spacing: 8) {
                Text("The official neon command-line tool was not found on this Mac. "
                    + "Install it and sign in, then check again:")
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                CodeBlock(text: "npm install -g neon\nneon login")
                Button("Check Again") { Task { await lookForCLI() } }
            }
        case .found(let profiles):
            if profiles.count > 1 {
                Field(label: "Profile") {
                    Picker("Profile", selection: $profile) {
                        ForEach(profiles) { profile in
                            Text(profile.name).tag(profile.name)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Uses the sign-in of the official neon CLI on this Mac. No key is stored by Neon Usage. "
                    + "For a second Neon login, give the CLI another profile, then check again:")
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                CodeBlock(text: "neon profile create work")
                Button("Check Again") { Task { await lookForCLI() } }
            }
        }
    }

    private func lookForCLI() async {
        guard let profiles = await AccountSetup.cliProfiles() else {
            cli = .missing
            return
        }
        cli = .found(profiles)
        if !profiles.contains(where: { $0.name == profile }), let first = profiles.first {
            profile = first.name
        }
    }

    private func add() {
        guard canAdd else { return }
        isWorking = true
        problem = nil
        Task {
            let result: Result<Account, AccountError>
            switch method {
            case .apiKey: result = await model.addAPIKeyAccount(name: name, key: key)
            case .neonCLI: result = await model.addCLIAccount(name: name, profile: profile)
            }
            isWorking = false
            switch result {
            case .failure(let error):
                problem = error.message
            case .success(let account):
                key = ""
                name = ""
                // Outside a sheet, `dismiss` would close the window instead.
                if showsCancel { dismiss() }
                if opensAfterAdding { await model.open(account) }
            }
        }
    }
}

/// A caption above its control, so the form reads top to bottom.
private struct Field<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryInk)
                .accessibilityHidden(true)
            content
        }
    }
}

private struct CodeBlock: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(.callout, design: .monospaced))
            .foregroundStyle(Theme.ink)
            .textSelection(.enabled)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.plane, in: .rect(cornerRadius: 6))
    }
}

// MARK: - Renaming

struct RenameAccountSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let account: Account
    @State private var name: String

    init(account: Account) {
        self.account = account
        // A one-time seed: the sheet edits its own copy until Rename is pressed.
        _name = State(initialValue: account.name)
    }

    private var canRename: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename Account")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(rename)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Rename", action: rename)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canRename)
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private func rename() {
        guard canRename else { return }
        model.rename(account, to: name)
        dismiss()
    }
}

// MARK: - Previews

#Preview("Accounts") {
    AccountsView()
        .frame(width: AccountsView.windowSize.width, height: AccountsView.windowSize.height)
        .environment(AppModel.sampleAccounts)
}

#Preview("First launch") {
    AccountsView()
        .frame(width: AccountsView.windowSize.width, height: AccountsView.windowSize.height)
        .environment(AppModel(settings: AppSettings(), persists: false))
}

#Preview("Add account") {
    AddAccountSheet(opensAfterAdding: false)
        .environment(AppModel.sampleAccounts)
}
