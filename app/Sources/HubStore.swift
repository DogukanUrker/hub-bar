// Asks the server for its status, keeps the latest answer, and sends notifications.

import AppKit
import Network
import SwiftUI
import UserNotifications

enum Keys {
    static let address = "address"
    static let compact = "barCompact"
    static let notifyJobs = "notifyJobs"
    static let notifyProblems = "notifyProblems"
    static let seenUntil = "seenUntil"
    static let showContainers = "showContainers"
    static let floatingOpen = "floatingOpen"
    static let serverName = "serverName"
}

@MainActor
final class HubStore: ObservableObject {
    static let shared = HubStore()

    @Published private(set) var status: Status?
    @Published private(set) var isOnline = false
    @Published private(set) var hasTried = false
    @Published private(set) var barImage = NSImage()

    private var server = UserDefaults.standard.string(forKey: Keys.address) ?? ""
    /// What the server calls itself, also while it is offline.
    private(set) var name = UserDefaults.standard.string(forKey: Keys.serverName) ?? "Hub"
    var hasAddress: Bool { Address.url(server) != nil }

    private let session: URLSession
    private let network = NWPathMonitor()
    private var rules: AlertRules
    private var timer: Timer?
    private var isLoading = false
    private var lastTry = Date.distantPast
    private var failingSince: Date?
    private var saidOffline = false
    private var barKey = ""

    private init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            Keys.compact: true, Keys.notifyJobs: true, Keys.notifyProblems: true,
        ])
        defaults.register(defaults: Dictionary(uniqueKeysWithValues: BarItem.allCases.map { ($0.key, $0.isOnByDefault) }))
        if defaults.object(forKey: Keys.seenUntil) == nil {
            defaults.set(Date().timeIntervalSince1970, forKey: Keys.seenUntil)
        }
        rules = AlertRules(seenUntil: defaults.double(forKey: Keys.seenUntil))

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        session = URLSession(configuration: config)
    }

    func start() {
        guard timer == nil else { return }
        network.start(queue: .global(qos: .utility))
        renderBar()

        let timer = Timer(timeInterval: 1.5, repeats: true) { _ in
            Task { @MainActor in HubStore.shared.tick() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in HubStore.shared.refresh() }
        }
        center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in HubStore.shared.renderBar() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                HubStore.shared.failingSince = nil
                HubStore.shared.refresh()
            }
        }
        refresh()
    }

    /// Live while a window of the app is open, every 5 seconds otherwise.
    private func tick() {
        if NSApp.keyWindow != nil || FloatingWindow.shared.isVisible || Date().timeIntervalSince(lastTry) >= 4.9 { refresh() }
    }

    func connect(to address: String) {
        let defaults = UserDefaults.standard
        guard Address.url(address) != nil else { return }
        if address != server {
            server = address
            name = "Hub"
            rules = AlertRules(seenUntil: Date().timeIntervalSince1970)
            defaults.set(address, forKey: Keys.address)
            defaults.set(rules.seenUntil, forKey: Keys.seenUntil)
            defaults.removeObject(forKey: Keys.serverName)
        }
        status = nil
        isOnline = false
        hasTried = false
        failingSince = nil
        saidOffline = false
        isLoading = false
        refresh()
    }

    func refresh() {
        guard !isLoading, let url = Address.url(server) else { return }
        let asked = server
        isLoading = true
        lastTry = Date()
        Task {
            var answer: Status?
            if let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200 {
                answer = try? JSONDecoder().decode(Status.self, from: data)
            }
            guard asked == server else { return }   // the address was changed in the meantime
            isLoading = false
            if let answer { succeed(answer) } else { fail() }
        }
    }

    private func succeed(_ new: Status) {
        status = new
        isOnline = true
        hasTried = true
        failingSince = nil

        let defaults = UserDefaults.standard
        if let new = new.name, new != name {
            name = new
            defaults.set(new, forKey: Keys.serverName)
        }
        let before = rules.seenUntil
        let jobs = rules.jobs(in: new)
        let problems = rules.newProblems(in: new)
        if rules.seenUntil != before { defaults.set(rules.seenUntil, forKey: Keys.seenUntil) }
        if defaults.bool(forKey: Keys.notifyJobs) { jobs.suffix(5).forEach(Notifier.send) }
        if defaults.bool(forKey: Keys.notifyProblems) {
            problems.forEach(Notifier.send)
            if saidOffline { Notifier.send(Alert(title: "\(name) is back online", body: "It has been up for \(Show.duration(new.uptime)).")) }
        }
        saidOffline = false
        renderBar()
    }

    private func fail() {
        let since = failingSince ?? Date()
        failingSince = since
        let seconds = Date().timeIntervalSince(since)
        if status == nil || seconds > 12 {
            isOnline = false
            hasTried = true
        }
        // Only after a real connection, and not when it is this Mac that has no network.
        if seconds > 90, !saidOffline, status != nil, network.currentPath.status == .satisfied {
            saidOffline = true
            if UserDefaults.standard.bool(forKey: Keys.notifyProblems) {
                Notifier.send(Alert(title: "\(name) is offline", body: "Your Mac can’t reach it."))
            }
        }
        renderBar()
    }

    /// Draws the menu bar item again, only when its text really changed.
    private func renderBar() {
        let content = BarContent(status: isOnline ? status : nil, isOffline: hasTried && !isOnline)
        guard content.key != barKey else { return }
        barKey = content.key
        barImage = content.render()
    }
}

enum Notifier {
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func send(_ alert: Alert) {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
