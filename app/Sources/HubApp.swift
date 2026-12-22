// Hub: a menu bar app that shows how the home server is doing.
//
// Rule for this folder: no @State, @Entry, @Previewable or #Preview. On the macOS 27 SDK
// they are macros whose plugin ships only with Xcode, and this app builds with the
// Command Line Tools alone. Use an ObservableObject or @AppStorage instead.

import AppKit
import ServiceManagement
import SwiftUI
import UserNotifications

@main
struct HubApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = HubStore.shared

    var body: some Scene {
        MenuBarExtra {
            PanelView(store: store)
        } label: {
            Image(nsImage: store.barImage)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        Notifier.requestPermission()
        HubStore.shared.start()
        FloatingWindow.shared.restore()
        if !HubStore.shared.hasAddress { SettingsWindow.show() }
    }

    /// Show notifications also while the panel is open.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}

// MARK: - Settings

@MainActor
enum SettingsWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let new = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(store: HubStore.shared)))
            new.title = "Hub Settings"
            new.styleMask = [.titled, .closable]
            new.isReleasedWhenClosed = false
            new.center()
            window = new
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

@MainActor
final class LoginItem: ObservableObject {
    @Published private(set) var isOn = SMAppService.mainApp.status == .enabled

    func set(_ on: Bool) {
        if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        isOn = SMAppService.mainApp.status == .enabled
    }
}

/// The address while it is being typed. It is used only after Connect.
@MainActor
final class AddressDraft: ObservableObject {
    @Published var text = UserDefaults.standard.string(forKey: Keys.address) ?? ""
}

private struct SettingsView: View {
    @ObservedObject var store: HubStore
    @StateObject private var draft = AddressDraft()
    @StateObject private var login = LoginItem()
    @AppStorage(Keys.compact) private var compact = true
    @AppStorage(Keys.notifyJobs) private var notifyJobs = true
    @AppStorage(Keys.notifyProblems) private var notifyProblems = true

    init(store: HubStore) { self.store = store }

    var body: some View {
        Form {
            Section {
                TextField("Address", text: $draft.text, prompt: Text("my-server"))
                    .onSubmit(connect)
                HStack {
                    connection.foregroundStyle(.secondary)
                    Spacer()
                    Button("Connect", action: connect).disabled(Address.url(draft.text) == nil)
                }
            } header: {
                Text("Server")
            }
            Section("Menu Bar") {
                Picker("Style", selection: $compact) {
                    Text("Compact").tag(true)
                    Text("One Line").tag(false)
                }
                ForEach(BarItem.allCases) { BarToggle(item: $0) }
            }
            Section("Notifications") {
                Toggle("Jobs", isOn: $notifyJobs)
                    .help("When a job longer than 5 minutes finishes, and whenever a job fails")
                Toggle("Problems", isOn: $notifyProblems)
                    .help("When the server goes offline, a service stops or a disk is almost full")
            }
            Section("General") {
                Toggle("Open at Login", isOn: Binding(get: { login.isOn }, set: { login.set($0) }))
            }
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 640)
    }

    private func connect() { store.connect(to: draft.text) }

    @ViewBuilder private var connection: some View {
        if !store.hasAddress {
            Text("Start hub-bar.py on your server first.")
        } else if store.isOnline {
            Label("Connected to \(store.name)", systemImage: "checkmark.circle.fill")
        } else {
            Text(store.hasTried ? "No answer from this address." : "Connecting…")
        }
    }
}

private struct BarToggle: View {
    let item: BarItem
    @AppStorage private var isOn: Bool

    init(item: BarItem) {
        self.item = item
        _isOn = AppStorage(wrappedValue: item.isOnByDefault, item.key)
    }

    var body: some View {
        Toggle(item.title, isOn: $isOn)
    }
}
