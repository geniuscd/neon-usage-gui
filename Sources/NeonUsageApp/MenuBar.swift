import AppKit
import NeonUsageCore
import SwiftUI

/// What sits in the menu bar: the icon, and beside it the estimated cost of the open
/// account over the selected range, unless the user turned that off.
struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            Image(systemName: "chart.line.uptrend.xyaxis")
            if model.settings.showCostInMenuBar, let total = model.totalCost {
                Text(Fmt.usd(total))
            }
        }
        .accessibilityLabel("Neon Usage")
        .task {
            // The Dock icon uses this when it is clicked with no window open.
            AppDelegate.showMainWindow = { [model, openWindow] in
                openWindow(id: model.isShowingDashboard ? WindowID.dashboard : WindowID.accounts)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }
}

/// The menu under the icon: the cost at a glance, and the way back into the app.
struct MenuBarMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        if model.isShowingDashboard {
            UsageItems(showDashboard: showDashboard)
            Divider()
            Button("Open Dashboard") { showDashboard(nil) }
            Button(model.isLoading ? "Refreshing…" : "Refresh") {
                Task { await model.refresh() }
            }
            .disabled(model.isLoading)
            Button("Accounts…") {
                model.showAccounts()
                show(WindowID.accounts)
            }
        } else {
            Text("No account is open")
            ForEach(model.settings.accounts) { account in
                Button("Open \(account.name)") {
                    // The account is open before the window is, so the right window appears.
                    model.startOpening(account)
                    show(WindowID.dashboard)
                }
            }
            Button("Show Sample Data") {
                model.loadDemo()
                show(WindowID.dashboard)
            }
            Divider()
            Button("Accounts…") { show(WindowID.accounts) }
        }
        Button("Settings…") {
            // A menu bar item does not bring its app forward by itself.
            NSApp.activate(ignoringOtherApps: true)
            openSettings()
        }
        Divider()
        Button("Quit Neon Usage") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// Opens the dashboard, on one organization when an id is given.
    private func showDashboard(_ organization: String?) {
        if let organization { model.scope = organization }
        show(WindowID.dashboard)
    }

    private func show(_ window: String) {
        openWindow(id: window)
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// The figures: the total, each organization and the most expensive projects.
/// A menu holds plain text only, so the amounts lead each line, where they line up.
private struct UsageItems: View {
    @Environment(AppModel.self) private var model
    let showDashboard: (String?) -> Void

    var body: some View {
        Text("\(model.accountTitle) · \(model.range.title)")
        if let total = model.totalCost {
            Text("\(Fmt.usd(total)) estimated cost")
            if !model.organizations.isEmpty {
                Divider()
                ForEach(model.organizations) { usage in
                    if usage.status == .ok {
                        Button("\(Fmt.usd(model.orgCosts[usage.org.id] ?? 0))  \(usage.org.name)") {
                            showDashboard(usage.org.id)
                        }
                    } else {
                        Text("No data  \(usage.org.name)")
                    }
                }
            }
            if !model.topProjects.isEmpty {
                Divider()
                Menu("Most Expensive Projects") {
                    ForEach(model.topProjects) { row in
                        Button("\(Fmt.usd(row.costTotal))  \(row.name)") {
                            showDashboard(row.orgId)
                        }
                    }
                }
            }
            if let report = model.report {
                Text("Updated \(report.generatedAt.formatted(date: .omitted, time: .shortened))")
            }
        } else if model.errorMessage != nil {
            // The dashboard shows the reason; a menu line has no room for it.
            Text("Could not load the usage")
        } else {
            Text("Loading…")
        }
    }
}
