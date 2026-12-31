import AppKit
import NeonUsageCore
import SwiftUI

@main
enum Entry {
    @MainActor
    static func main() {
        if CommandLine.arguments.contains("--snapshot") {
            Snapshot.run(arguments: CommandLine.arguments)
        } else {
            NeonUsageApp.main()
        }
    }
}

struct NeonUsageApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.atLaunch()

    var body: some Scene {
        // The launcher: a compact window that lists the accounts.
        Window("Neon Usage Accounts", id: WindowID.accounts) {
            AccountsView()
                .ignoresSafeArea(.container, edges: .top)
                .frame(width: AccountsView.size.width, height: AccountsView.size.height)
                .modifier(WindowSwitching(own: WindowID.accounts))
                .environment(model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .windowBackgroundDragBehavior(.enabled)
        .defaultPosition(.center)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(model.isShowingDashboard ? .suppressed : .presented)
        // Which window is on screen follows the model, so neither gets a Window menu item.
        .commandsRemoved()
        .commands {
            CommandGroup(after: .appSettings) {
                Button("Accounts…") { model.showAccounts() }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                    .disabled(!model.isShowingDashboard)
            }
            CommandGroup(after: .toolbar) {
                Button("Refresh") { Task { await model.refresh() } }
                    .keyboardShortcut("r")
                    .disabled(model.isLoading || !model.isShowingDashboard)
                Divider()
                // ⌘1 … ⌘5 switch what the charts measure.
                ForEach(Array(zip(Measure.allCases, 1...9)), id: \.0) { measure, number in
                    Button("Show \(measure.title)") { model.measure = measure }
                        .keyboardShortcut(KeyEquivalent(Character("\(number)")))
                        .disabled(model.measure == measure || !model.isShowingDashboard)
                }
                Divider()
            }
            CommandGroup(replacing: .help) {
                if let url = URL(string: NeonUsageVersion.repositoryURL) {
                    Link("Neon Usage on GitHub", destination: url)
                }
                if let url = URL(string: "https://console.neon.tech") {
                    Link("Open the Neon Console", destination: url)
                }
            }
        }

        // The dashboard of the account that is open.
        Window("Neon Usage", id: WindowID.dashboard) {
            DashboardView()
                .frame(minWidth: 1080, minHeight: 640)
                .modifier(WindowSwitching(own: WindowID.dashboard))
                .environment(model)
        }
        .defaultSize(width: 1240, height: 860)
        // The window can grow freely but never shrinks below what the dashboard needs.
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        .defaultPosition(.center)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(model.isShowingDashboard ? .presented : .suppressed)
        .commandsRemoved()

        Settings {
            SettingsView()
                .environment(model)
        }

        MenuBarExtra(isInserted: Bindable(model).settings.showMenuBarIcon) {
            MenuBarMenu()
                .environment(model)
        } label: {
            MenuBarLabel()
                .environment(model)
        }
        .menuBarExtraStyle(.menu)
    }
}

/// Keeps exactly one of the two windows on screen: the launcher while no account is open,
/// the dashboard while one is. Each window watches the model and hands over to the other.
private struct WindowSwitching: ViewModifier {
    /// The id of the window this modifier sits in.
    let own: String

    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    func body(content: Content) -> some View {
        content
            .task { await model.start() }
            .onChange(of: model.isShowingDashboard, initial: true) { _, showsDashboard in
                let wanted = showsDashboard ? WindowID.dashboard : WindowID.accounts
                guard wanted != own else { return }
                // The other window opens before this one closes, and the app is told not to
                // quit in between, when for a moment it may have no window at all.
                AppDelegate.isSwitchingWindows = true
                openWindow(id: wanted)
                dismissWindow(id: own)
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    AppDelegate.isSwitchingWindows = false
                }
            }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// True while one window hands over to the other.
    static var isSwitchingWindows = false
    /// Opens the window that fits the app's state. Set by the menu bar item, which is the
    /// one piece of the interface still there when every window is closed.
    static var showMainWindow: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when the binary runs outside an .app bundle (swift run).
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        if Self.isSwitchingWindows { return false }
        // With its menu bar item the app lives on there; without it, closing the window quits.
        return !AppSettings.load().showMenuBarIcon
    }

    /// A click on the Dock icon while no window is open.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !hasVisibleWindows, let showMainWindow = Self.showMainWindow else { return true }
        showMainWindow()
        return false
    }
}

/// Renders a view to a PNG without showing a window, for checking the UI from the command line:
/// `NeonUsageApp --snapshot out.png [--demo] [--dark] [--scope <org name>] [--measure compute]
///   [--range last7Days] [--view general|account|pricing|accounts|first-launch|add-account]
///   [--size 1280x900] [--hover 0.6]
///   [--scale 2]`
/// `--demo` renders invented accounts and usage instead of yours. Nothing is ever saved.
/// `--hover` pins the trend chart's tooltip at that fraction of the range.
/// `--scale` sets pixels per point; 2 gives a Retina-sharp image.
@MainActor
enum Snapshot {
    static func run(arguments: [String]) {
        func option(_ name: String) -> String? {
            guard let index = arguments.firstIndex(of: name), arguments.count > index + 1 else { return nil }
            return arguments[index + 1]
        }
        guard let path = option("--snapshot") else {
            FileHandle.standardError.write(Data("--snapshot needs a file path\n".utf8))
            exit(2)
        }
        let dark = arguments.contains("--dark")
        let view = option("--view") ?? "dashboard"
        var size = CGSize(width: 560, height: 590)
        if view == "dashboard" { size = CGSize(width: 1280, height: 1500) }
        if view == "accounts" || view == "first-launch" { size = AccountsView.windowSize }
        if let raw = option("--size")?.split(separator: "x").compactMap({ Double($0) }), raw.count == 2 {
            size = CGSize(width: raw[0], height: raw[1])
        }

        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)

        let isDemo = arguments.contains("--demo")
        let showsUsage = !["accounts", "first-launch", "add-account", "add-account-cli"].contains(view)
        var settings = isDemo ? AppSettings() : AppSettings.load()
        if isDemo, view != "first-launch" {
            settings.accounts = SampleData.accounts
            settings.currentAccountID = SampleData.accounts.first?.id
        }
        if let range = option("--range").flatMap(DateRangePreset.init(rawValue:)) { settings.defaultRange = range }
        // A snapshot must never change the settings file, whatever it renders.
        let model = AppModel(settings: settings, persists: false)
        if let measure = option("--measure").flatMap(Measure.init(rawValue:)) { model.measure = measure }

        Task { @MainActor in
            if showsUsage, isDemo {
                model.loadDemo()
            } else if showsUsage {
                // The account used last; with none saved, the neon CLI's own sign-in.
                let account = settings.currentAccount ?? settings.accounts.first
                    ?? Account(name: "Neon CLI", kind: .neonCLI, cliProfile: Account.defaultCLIProfile)
                await model.open(account)
            }
            if let name = option("--scope") {
                model.scope = model.organizations.first { $0.org.name.lowercased() == name.lowercased() }?.org.id
            }
            // Type erasure is fine here: this harness picks one of several unrelated roots once.
            let root: AnyView
            switch view {
            case "general": root = AnyView(GeneralSettings().environment(model))
            case "account": root = AnyView(AccountSettings().environment(model))
            case "pricing": root = AnyView(PricingSettings().environment(model))
            case "accounts", "first-launch": root = AnyView(AccountsView().environment(model))
            case "add-account", "add-account-cli":
                root = AnyView(
                    AddAccountSheet(opensAfterAdding: false, startingWith: view == "add-account" ? .apiKey : .neonCLI)
                        .environment(model)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.surface)
                )
            default:
                root = AnyView(
                    DashboardView()
                        .environment(model)
                        .environment(\.pinnedHoverFraction, option("--hover").flatMap(Double.init))
                )
            }
            let hosting = NSHostingView(rootView: root.frame(width: size.width, height: size.height))
            hosting.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(
                contentRect: hosting.frame, styleMask: [.titled], backing: .buffered, defer: false
            )
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = hosting
            hosting.layoutSubtreeIfNeeded()
            // Give SwiftUI a few run-loop turns to lay out charts and tables.
            try? await Task.sleep(for: .seconds(1.5))
            hosting.layoutSubtreeIfNeeded()

            // An offscreen window has no screen to take a backing scale from, so the bitmap
            // is sized by hand: `scale` pixels for every point.
            let scale = max(1, min(4, option("--scale").flatMap(Int.init) ?? 1))
            guard let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ) else {
                FileHandle.standardError.write(Data("could not create a bitmap\n".utf8))
                exit(1)
            }
            bitmap.size = size
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
            do {
                try png.write(to: URL(fileURLWithPath: path))
                print("wrote \(path)" + (model.errorMessage.map { " (load error: \($0))" } ?? ""))
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("could not write \(path): \(error)\n".utf8))
                exit(1)
            }
        }
        application.run()
    }
}
