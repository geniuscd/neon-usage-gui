import NeonUsageCore
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
            AccountSettings()
                .tabItem { Label("Account", systemImage: "person.crop.circle") }
            PricingSettings()
                .tabItem { Label("Pricing", systemImage: "dollarsign.circle") }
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

            Section("Organizations") {
                let known = knownOrganizations
                if known.isEmpty {
                    Text("Organizations appear here after the first refresh.")
                        .foregroundStyle(.secondary)
                }
                ForEach(known) { org in
                    Toggle(isOn: included(org.id)) {
                        HStack {
                            Text(org.name)
                            Text((org.plan ?? "").capitalized)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var knownOrganizations: [Organization] {
        guard let report = model.report else { return [] }
        return (report.orgs.map(\.org) + report.excluded)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func included(_ id: String) -> Binding<Bool> {
        Binding(
            get: { !model.settings.excludedOrgIDs.contains(id) },
            set: { isOn in
                var excluded = model.settings.excludedOrgIDs.filter { $0 != id }
                if !isOn { excluded.append(id) }
                model.settings.excludedOrgIDs = excluded
                Task { await model.refresh() }
            }
        )
    }
}

// MARK: - Account

struct AccountSettings: View {
    @Environment(AppModel.self) private var model
    @State private var newKey = ""
    @State private var hasSavedKey = Keychain.hasAPIKey
    @State private var status: String?
    @State private var isWorking = false

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("Sign in with", selection: $model.settings.authMode) {
                    ForEach(AuthMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .onChange(of: model.settings.authMode) {
                    Task { await model.refresh() }
                }
                LabeledContent("Currently using") {
                    Text(model.credentialSource?.title ?? "Nothing yet")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            } footer: {
                Text("Automatic uses the NEON_API_KEY variable, then a saved API key, "
                    + "then the official neon CLI's browser sign-in (neon login).")
            }

            Section {
                SecureField("Neon API key", text: $newKey, prompt: Text(hasSavedKey ? "A key is saved" : "napi_…"))
                HStack {
                    Button("Save Key") { saveKey() }
                        .disabled(newKey.trimmingCharacters(in: .whitespaces).count < 20 || isWorking)
                    Button("Remove Saved Key", role: .destructive) { removeKey() }
                        .disabled(!hasSavedKey || isWorking)
                    Spacer()
                    if isWorking { ProgressView().controlSize(.small) }
                }
                if let status {
                    Text(status)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("API key")
            } footer: {
                Text("Optional. Create a personal key at console.neon.tech/app/settings/api-keys. "
                    + "It is checked first, then stored in your macOS Keychain, never in a file.")
            }
        }
        .formStyle(.grouped)
    }

    private func saveKey() {
        let key = newKey
        isWorking = true
        status = nil
        Task {
            defer { isWorking = false }
            if let problem = await model.connect(apiKey: key) {
                status = "Not saved. \(problem)"
            } else {
                newKey = ""
                hasSavedKey = true
                status = "Saved in your Keychain and in use."
            }
        }
    }

    private func removeKey() {
        do {
            try Keychain.deleteAPIKey()
            hasSavedKey = false
            status = "Removed the saved key."
            Task { await model.refresh() }
        } catch {
            status = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        }
    }
}

// MARK: - Pricing

struct PricingSettings: View {
    @Environment(AppModel.self) private var model
    @State private var plan = "launch"

    private var planNames: [String] { model.settings.prices.plans.keys.sorted() }

    var body: some View {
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
                rate("Compute", \.computePerCUHour, unit: "$ per CU-hour")
                rate("Storage", \.storagePerGBMonth, unit: "$ per GB-month")
                rate("Instant restore", \.instantRestorePerGBMonth, unit: "$ per GB-month")
                rate("Snapshots", \.snapshotPerGBMonth, unit: "$ per GB-month")
                rate("Public egress allowance", \.publicTransferIncludedGB, unit: "GB per project per month")
                rate("Public egress", \.publicTransferPerGB, unit: "$ per GB above the allowance")
                rate("Private egress", \.privateTransferPerGB, unit: "$ per GB")
                rate("Included child branches", \.includedChildBranches, unit: "per project")
                rate("Extra branches", \.extraBranchPerMonth, unit: "$ per branch-month")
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

    private func rate(_ title: String, _ keyPath: WritableKeyPath<PlanRates, Double>, unit: String) -> some View {
        let binding = Binding<Double>(
            get: { model.settings.prices.plans[plan]?[keyPath: keyPath] ?? 0 },
            set: { model.settings.prices.plans[plan]?[keyPath: keyPath] = max(0, $0) }
        )
        return LabeledContent(title) {
            HStack(spacing: 8) {
                TextField(title, value: binding, format: .number.precision(.fractionLength(0...4)))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 80)
                Text(unit)
                    .foregroundStyle(.secondary)
                    .frame(width: 190, alignment: .leading)
            }
        }
    }
}
