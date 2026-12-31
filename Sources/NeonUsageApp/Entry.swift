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
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("Neon Usage") {
            DashboardView()
                .environment(model)
                .frame(minWidth: 1080, minHeight: 640)
        }
        .defaultSize(width: 1240, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .toolbar) {
                Button("Refresh") { Task { await model.refresh() } }
                    .keyboardShortcut("r")
                    .disabled(model.isLoading)
            }
        }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when the binary runs outside an .app bundle (swift run).
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

/// Renders a view to a PNG without showing a window, for checking the UI from the command line:
/// `NeonUsageApp --snapshot out.png [--demo] [--dark] [--scope <org name>] [--measure compute]
///   [--range last7Days] [--view general|account|pricing|welcome] [--size 1280x900]`
/// `--demo` renders invented sample data instead of the signed-in account.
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
        var size = view == "dashboard" ? CGSize(width: 1280, height: 1500) : CGSize(width: 560, height: 590)
        if let raw = option("--size")?.split(separator: "x").compactMap({ Double($0) }), raw.count == 2 {
            size = CGSize(width: raw[0], height: raw[1])
        }

        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)

        var settings = AppSettings.load()
        if let range = option("--range").flatMap(DateRangePreset.init(rawValue:)) { settings.defaultRange = range }
        let model = AppModel(settings: settings)
        if let measure = option("--measure").flatMap(Measure.init(rawValue:)) { model.measure = measure }

        Task { @MainActor in
            if arguments.contains("--demo") {
                model.loadDemo()
            } else {
                await model.refresh()
            }
            if let name = option("--scope") {
                model.scope = model.organizations.first { $0.org.name.lowercased() == name.lowercased() }?.org.id
            }
            let root: AnyView
            switch view {
            case "general": root = AnyView(GeneralSettings().environment(model))
            case "account": root = AnyView(AccountSettings().environment(model))
            case "pricing": root = AnyView(PricingSettings().environment(model))
            case "welcome": root = AnyView(WelcomeView().environment(model).background(Theme.plane))
            default: root = AnyView(DashboardView().environment(model))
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
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            hosting.layoutSubtreeIfNeeded()

            guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
                FileHandle.standardError.write(Data("could not create a bitmap\n".utf8))
                exit(1)
            }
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
