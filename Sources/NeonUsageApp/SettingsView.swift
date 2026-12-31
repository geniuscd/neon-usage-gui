import NeonUsageCore
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Accounts", systemImage: "person.2.crop.square.stack") { AccountSettings() }
            Tab("Pricing", systemImage: "dollarsign.circle") { PricingSettings() }
        }
        .frame(width: 560, height: 590)
    }
}

// MARK: - General

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("Range shown at launch", selection: $model.settings.defaultRange) {
                    ForEach(DateRangePreset.allCases, id: \.self) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                Picker("Refresh automatically", selection: $model.settings.autoRefreshMinutes) {
                    Text("Off").tag(0)
                    Text("Every 15 minutes").tag(15)
                    Text("Every 30 minutes").tag(30)
                    Text("Every hour").tag(60)
                }
            } footer: {
                Text("Neon updates consumption data about every 15 minutes.")
            }

            Section {
                Toggle("Show Neon Usage in the menu bar", isOn: $model.settings.showMenuBarIcon)
                Toggle("Show the estimated cost beside the icon", isOn: $model.settings.showCostInMenuBar)
                    .disabled(!model.settings.showMenuBarIcon)
            } header: {
                Text("Menu bar")
            } footer: {
                Text(model.settings.showMenuBarIcon
                    ? "Neon Usage keeps running in the menu bar after you close its windows. "
                        + "Quit it from the menu bar or with ⌘Q."
                    : "Without the menu bar icon, closing the last window quits Neon Usage.")
            }

            Section {
                let known = model.knownOrganizations
                if known.isEmpty {
                    Text("Organizations appear here after the first refresh.")
                        .foregroundStyle(.secondary)
                }
                ForEach(known) { org in
                    Toggle(isOn: $model[includesOrganization: org.id]) {
                        HStack {
                            Text(org.name)
                            Text((org.plan ?? "").capitalized)
                                .foregroundStyle(.secondary)
                        }
                    }
                    // The sample organizations are not real choices to remember.
                    .disabled(model.isDemo)
                }
            } header: {
                Text("Organizations")
            } footer: {
                Text(model.isDemo
                    ? "These are the sample organizations. Open an account to choose among your own."
                    : "Organizations that are switched off are not fetched and not counted.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Accounts

struct AccountSettings: View {
    @Environment(AppModel.self) private var model
    @State private var isAdding = false

    var body: some View {
        @Bindable var model = model
        let accounts = model.settings.accounts
        Form {
            Section {
                Toggle("Open the last used account at launch", isOn: $model.settings.openLastAccountAtLaunch)
                LabeledContent("Currently using") {
                    Text(model.credentialSource?.title ?? "No account is open")
                        .multilineTextAlignment(.trailing)
                }
            } footer: {
                Text("When this is off, Neon Usage starts on the list of accounts.")
            }

            Section {
                if accounts.isEmpty {
                    Text("No accounts yet.")
                        .foregroundStyle(.secondary)
                } else {
                    AccountList(accounts: accounts, currentID: model.settings.currentAccountID, showsOpen: false)
                }
                Button("Add Account…", systemImage: "plus") { isAdding = true }
            } header: {
                Text("Accounts")
            } footer: {
                Text("API keys are kept in your macOS Keychain, never in a file. "
                    + "Deleting an account removes its key from the Keychain.")
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $isAdding) {
            AddAccountSheet(opensAfterAdding: false)
        }
    }
}

// MARK: - Pricing

struct PricingSettings: View {
    @Environment(AppModel.self) private var model
    @State private var plan = "launch"

    private var planNames: [String] { model.settings.prices.plans.keys.sorted() }

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("Plan", selection: $plan) {
                    ForEach(planNames, id: \.self) { name in
                        Text(name.capitalized).tag(name)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section {
                RateRow(title: "Compute", unit: "$ per CU-hour",
                        value: $model[rate: \.computePerCUHour, plan: plan])
                RateRow(title: "Storage", unit: "$ per GB-month",
                        value: $model[rate: \.storagePerGBMonth, plan: plan])
                RateRow(title: "Instant restore", unit: "$ per GB-month",
                        value: $model[rate: \.instantRestorePerGBMonth, plan: plan])
                RateRow(title: "Snapshots", unit: "$ per GB-month",
                        value: $model[rate: \.snapshotPerGBMonth, plan: plan])
                RateRow(title: "Public egress allowance", unit: "GB per project per month",
                        value: $model[rate: \.publicTransferIncludedGB, plan: plan])
                RateRow(title: "Public egress", unit: "$ per GB above the allowance",
                        value: $model[rate: \.publicTransferPerGB, plan: plan])
                RateRow(title: "Private egress", unit: "$ per GB",
                        value: $model[rate: \.privateTransferPerGB, plan: plan])
                RateRow(title: "Included child branches", unit: "per project",
                        value: $model[rate: \.includedChildBranches, plan: plan])
                RateRow(title: "Extra branches", unit: "$ per branch-month",
                        value: $model[rate: \.extraBranchPerMonth, plan: plan])
            } footer: {
                Text("Defaults are Neon's published rates as read on 31 December 2026. "
                    + "Organizations on a plan not listed here are shown without a cost.")
            }

            Section {
                Button("Reset to Published Rates") {
                    model.settings.prices = .standard
                }
                .disabled(model.settings.prices == .standard)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            if !planNames.contains(plan), let first = planNames.first { plan = first }
        }
    }
}

private struct RateRow: View {
    let title: String
    let unit: String
    @Binding var value: Double

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                TextField(title, value: $value, format: .number.precision(.fractionLength(0...4)))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 80)
                    .accessibilityLabel("\(title), \(unit)")
                Text(unit)
                    .foregroundStyle(.secondary)
                    .frame(width: 190, alignment: .leading)
                    .accessibilityHidden(true)
            }
        }
    }
}

// MARK: - Previews

#Preview("General") {
    GeneralSettings()
        .environment(AppModel.sample)
        .frame(width: 560, height: 590)
}

#Preview("Pricing") {
    PricingSettings()
        .environment(AppModel.sample)
        .frame(width: 560, height: 590)
}
