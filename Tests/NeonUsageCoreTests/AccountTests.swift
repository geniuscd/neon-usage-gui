import Foundation
import Testing
@testable import NeonUsageCore

private func message(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? String(describing: error)
}

@Suite struct AccountSettingsTests {
    @Test func accountsSurviveASaveAndLoad() throws {
        var settings = AppSettings()
        let work = settings.add(Account(name: "Work", kind: .apiKey, owner: "dana@acme.example"))
        settings.add(Account(name: "Client", kind: .neonCLI, cliProfile: "client"))
        settings.currentAccountID = work.id
        settings.openLastAccountAtLaunch = true

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = folder.appendingPathComponent("settings.json")
        defer { try? FileManager.default.removeItem(at: folder) }
        try settings.save(to: url)
        let loaded = AppSettings.load(from: url)

        #expect(loaded == settings)
        #expect(loaded.currentAccount?.name == "Work")
        // The file is where accounts are listed, never where their keys are kept.
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains("napi_"))
    }

    @Test func settingsWrittenBeforeAccountsExistedStillLoad() throws {
        let old = #"{"authMode":"neonCLI","autoRefreshMinutes":30,"excludedOrgIDs":["org-1"]}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(old.utf8))
        #expect(settings.accounts.isEmpty)
        #expect(settings.currentAccountID == nil)
        #expect(settings.openLastAccountAtLaunch == false)
        #expect(settings.autoRefreshMinutes == 30)
        #expect(settings.excludedOrgIDs == ["org-1"])
    }

    @Test func theMenuBarItemIsOnUnlessASettingsFileSaysOtherwise() throws {
        let older = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"autoRefreshMinutes": 15}"#.utf8))
        #expect(older.showMenuBarIcon)
        #expect(older.showCostInMenuBar)
        #expect(older.autoRefreshMinutes == 15)

        var changed = AppSettings()
        changed.showMenuBarIcon = false
        changed.showCostInMenuBar = false
        let reloaded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(changed))
        #expect(!reloaded.showMenuBarIcon)
        #expect(!reloaded.showCostInMenuBar)
    }

    @Test func aSecondAccountWithTheSameNameGetsANumber() {
        var settings = AppSettings()
        settings.add(Account(name: "Work", kind: .apiKey))
        let second = settings.add(Account(name: "work", kind: .apiKey))
        let third = settings.add(Account(name: "Work", kind: .neonCLI))
        #expect(second.name == "work 2")
        #expect(third.name == "Work 3")
    }

    @Test func namesAreFoundWithoutRegardToCase() {
        var settings = AppSettings()
        let work = settings.add(Account(name: "Work", kind: .apiKey))
        #expect(settings.account(named: " work ")?.id == work.id)
        #expect(settings.account(named: "play") == nil)
    }

    @Test func removingTheCurrentAccountLeavesNoCurrentAccount() {
        var settings = AppSettings()
        let work = settings.add(Account(name: "Work", kind: .apiKey))
        let play = settings.add(Account(name: "Play", kind: .apiKey))
        settings.currentAccountID = work.id
        settings.removeAccount(id: work.id)
        #expect(settings.accounts.map(\.id) == [play.id])
        #expect(settings.currentAccount == nil)
    }

    @Test func renamingKeepsNamesUniqueAndRefusesAnEmptyName() {
        var settings = AppSettings()
        let work = settings.add(Account(name: "Work", kind: .apiKey))
        let play = settings.add(Account(name: "Play", kind: .apiKey))
        let blank = settings.renameAccount(id: play.id, to: "  ")
        #expect(blank == false)
        #expect(settings.accounts.last?.name == "Play")

        let clash = settings.renameAccount(id: play.id, to: "Work")
        #expect(clash)
        #expect(settings.accounts.last?.name == "Work 2")

        // Renaming an account to its own name does not count as a clash.
        let same = settings.renameAccount(id: work.id, to: "work")
        #expect(same)
        #expect(settings.accounts.first?.name == "work")
    }

    @Test func aCLIProfileIsFoundWhetherOrNotItWasNamed() {
        var settings = AppSettings()
        let implicit = settings.add(Account(name: "Mine", kind: .neonCLI))
        let client = settings.add(Account(name: "Client", kind: .neonCLI, cliProfile: "client"))
        settings.add(Account(name: "Key", kind: .apiKey))
        #expect(settings.cliAccount(profile: "DEFAULT")?.id == implicit.id)
        #expect(settings.cliAccount(profile: "client")?.id == client.id)
        #expect(settings.cliAccount(profile: "other") == nil)
    }

    @Test func theSummarySaysHowAnAccountSignsIn() {
        #expect(Account(name: "Work", kind: .apiKey, owner: "dana@acme.example").summary == "API key · dana@acme.example")
        #expect(Account(name: "Work", kind: .neonCLI, cliProfile: "DEFAULT").summary == "Neon CLI")
        #expect(Account(name: "Work", kind: .neonCLI, cliProfile: "client").summary == "Neon CLI profile client")
        // An account named after its owner does not repeat the name.
        #expect(Account(name: "dana@acme.example", kind: .apiKey, owner: "dana@acme.example").summary == "API key")
    }
}

@Suite struct AuthResolverTests {
    private let key = "napi_" + String(repeating: "x", count: 40)

    private func settings() -> (AppSettings, work: Account, play: Account) {
        var settings = AppSettings()
        let work = settings.add(Account(name: "Work", kind: .apiKey))
        let play = settings.add(Account(name: "Play", kind: .apiKey))
        return (settings, work, play)
    }

    @Test func aNamedAccountWinsOverEverythingElse() throws {
        var (settings, work, play) = settings()
        settings.currentAccountID = work.id
        let auth = try AuthResolver.resolve(
            settings: settings, accountName: "play",
            environment: ["NEON_API_KEY": key], readKey: { _ in key }
        )
        #expect(auth.account?.id == play.id)
        #expect(auth.source == .keychain(account: "Play"))
    }

    @Test func theEnvironmentVariableWinsOverSavedAccounts() throws {
        var (settings, work, _) = settings()
        settings.currentAccountID = work.id
        let auth = try AuthResolver.resolve(
            settings: settings, environment: ["NEON_API_KEY": key], readKey: { _ in key }
        )
        #expect(auth.source == .environment)
        #expect(auth.account == nil)
    }

    @Test func theCurrentAccountIsUsedThenTheFirstOne() throws {
        var (settings, work, play) = settings()
        settings.currentAccountID = play.id
        let current = try AuthResolver.resolve(settings: settings, environment: [:], readKey: { _ in key })
        #expect(current.account?.id == play.id)

        settings.currentAccountID = nil
        let first = try AuthResolver.resolve(settings: settings, environment: [:], readKey: { _ in key })
        #expect(first.account?.id == work.id)
    }

    @Test func anUnknownAccountNameListsTheSavedOnes() {
        let (settings, _, _) = settings()
        do {
            _ = try AuthResolver.resolve(settings: settings, accountName: "nope", environment: [:], readKey: { _ in key })
            Issue.record("an unknown account name should not resolve")
        } catch {
            #expect(message(of: error).contains("Saved accounts: Play, Work"))
        }
    }

    @Test func anAccountWhoseKeyLeftTheKeychainSaysSo() {
        let (settings, work, _) = settings()
        do {
            _ = try AuthResolver.resolve(account: work, environment: [:], readKey: { _ in nil })
            Issue.record("a missing key should not resolve")
        } catch {
            #expect(message(of: error).contains("no longer in the Keychain"))
        }
        _ = settings
    }
}

@Suite struct NeonCLIProfileTests {
    @Test func theProfileIsPassedToTheCLI() {
        let query = [URLQueryItem(name: "org_id", value: "org-1")]
        #expect(NeonCLITransport.arguments(path: "/projects", query: query, profile: "client")
            == ["api", "-i", "/projects", "-Q", "org_id=org-1", "--profile", "client"])
        #expect(NeonCLITransport.arguments(path: "/users/me", query: [], profile: nil) == ["api", "-i", "/users/me"])
    }

    @Test func readsTheProfileListTheCLIPrints() throws {
        let json = """
        [{"active":"*","name":"DEFAULT","account":"b9fe","auth":"oauth","scope":"account","storage":"file"},
         {"active":"","name":"client","account":"77aa","auth":"api_key"}]
        """
        let profiles = try NeonCLIProfile.decodeList(Data(json.utf8))
        #expect(profiles.map(\.name) == ["DEFAULT", "client"])
        #expect(profiles.first?.auth == "oauth")
    }

    @Test func aSignedOutCLIGetsAShortMessage() {
        let stderr = "ERROR: Not signed in: profile \"DEFAULT\" has no stored credential, and this shell has no terminal.\nSign in with a browser…"
        do {
            _ = try NeonCLITransport.parse(stdout: Data(), stderr: Data(stderr.utf8), exitCode: 1)
            Issue.record("a signed-out CLI should not parse as a response")
        } catch {
            #expect(message(of: error) == "The neon CLI is not signed in. Run `neon login` in Terminal, then try again.")
        }
    }
}

/// Touches the real login Keychain, so it runs only when asked:
/// `NEON_USAGE_KEYCHAIN_TESTS=1 swift test`. It cleans up after itself.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["NEON_USAGE_KEYCHAIN_TESTS"] != nil))
struct KeychainTests {
    @Test func eachAccountHasItsOwnKey() throws {
        let first = UUID()
        let second = UUID()
        defer {
            try? Keychain.deleteAPIKey(for: first)
            try? Keychain.deleteAPIKey(for: second)
        }
        try Keychain.saveAPIKey("test-key-one", for: first, label: "test one")
        try Keychain.saveAPIKey("test-key-two", for: second, label: "test two")
        #expect(Keychain.readAPIKey(for: first) == "test-key-one")
        #expect(Keychain.readAPIKey(for: second) == "test-key-two")

        try Keychain.deleteAPIKey(for: first)
        #expect(Keychain.readAPIKey(for: first) == nil)
        #expect(Keychain.readAPIKey(for: second) == "test-key-two")
        // Deleting a key that is already gone is not an error.
        try Keychain.deleteAPIKey(for: first)
    }
}
