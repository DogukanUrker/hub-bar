// What the server sends, how numbers are written, and what is worth a notification.
// Foundation only, so this file also compiles and is tested on Linux (see tests/).

import Foundation

/// Optional parts are left out by servers that don't have them, and then the app hides them.
struct Status: Decodable {
    struct CPU: Decodable { var percent: Double; var temp: Double?; var load: Double; var cores: [Double] }
    struct GPU: Decodable {
        var name: String; var percent: Double; var temp, watts, wattLimit, fan: Double?
        var used, total: Double
        var model, holder: String?
    }
    struct Memory: Decodable { var used, total, swapUsed, swapTotal: Double }
    struct Disk: Decodable, Identifiable {
        var name: String; var used, free, percent, read, write: Double
        var id: String { name }
    }
    struct Network: Decodable { var down, up: Double; var vpnDown, vpnUp: Double? }
    struct Job: Decodable, Identifiable {
        var name: String; var memory, cpu, age: Double; var waiting: Bool
        var id: String { name }
    }
    struct Run: Decodable, Identifiable {
        var name: String; var model: String?
        var done, total: Double; var eta: Double?
        var passed, failed: Int?; var text: String
        var id: String { name + (model ?? "") }
    }
    /// `code` is nil when the job was stopped or killed before it could write one.
    struct Finished: Decodable, Identifiable {
        var name: String; var code: Int?; var end, seconds: Double
        var id: String { "\(name)-\(end)" }
    }
    struct Container: Decodable, Identifiable {
        var name: String; var memory, cpu: Double; var ok: Bool
        var id: String { name }
    }
    struct Claude: Decodable { var sessions: Int; var memory: Double; var claims: [String] }
    struct History: Decodable { var cpu, gpu, vram, ram, io, net: [Double?] }

    var name: String?
    var time, uptime: Double
    var cpu: CPU
    var gpu: GPU?
    var memory: Memory
    var disks: [Disk]
    var network: Network
    var jobs: [Job]?
    var runs: [Run]?
    var finished: [Finished]?
    var containers: [Container]?
    var claude: Claude?
    var problems: [String]
    var history: History
}

enum Address {
    static let port = 1131

    /// "server", "server:1131", "192.168.1.5" or "https://status.example.com" as the full link, nil if it can't be one.
    static func url(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, var parts = URLComponents(string: text.contains("://") ? text : "http://" + text),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty else { return nil }
        if parts.port == nil, scheme == "http" { parts.port = port }
        if !parts.path.hasSuffix("/status.json") {
            parts.path = (parts.path.hasSuffix("/") ? String(parts.path.dropLast()) : parts.path) + "/status.json"
        }
        return parts.url
    }
}

/// Numbers in the user's own number format ("11.1" or "11,1").
enum Show {
    static func number(_ value: Double, _ digits: Int = 0) -> String {
        value.formatted(.number.precision(.fractionLength(digits)))
    }
    static func percent(_ value: Double) -> String { number(value) + "%" }
    static func degrees(_ value: Double) -> String { number(value) + "°" }

    /// Binary units.
    static func size(_ bytes: Double) -> String {
        let mb = bytes / 1_048_576
        if mb < 973 { return number(mb) + " MB" }
        let gb = mb / 1024
        return number(gb, gb < 100 ? 1 : 0) + " GB"
    }
    static func rate(_ bytes: Double) -> String {
        if bytes < 1_048_576 { return number(bytes / 1024) + " KB/s" }
        let mb = bytes / 1_048_576
        return number(mb, mb < 100 ? 1 : 0) + " MB/s"
    }
    static func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds) / 60
        if minutes < 1 { return "<1 min" }
        if minutes < 60 { return "\(minutes) min" }
        if minutes < 1440 { return "\(minutes / 60) hr" + (minutes < 600 && minutes % 60 > 0 ? " \(minutes % 60) min" : "") }
        let days = minutes / 1440
        return days == 1 ? "1 day" : "\(days) days"
    }
}

struct Alert: Equatable { var title: String; var body: String }

/// Compares each new status with what was seen before.
struct AlertRules {
    /// Finished jobs up to this moment were already reported (or are older than the app).
    var seenUntil: Double
    var minimumSeconds: Double = 300
    private var problems: Set<String>?

    init(seenUntil: Double) { self.seenUntil = seenUntil }

    mutating func jobs(in status: Status) -> [Alert] {
        let new = (status.finished ?? []).filter { $0.end > seenUntil }.sorted { $0.end < $1.end }
        if let last = new.last { seenUntil = last.end }
        return new.compactMap { job in
            let time = Show.duration(job.seconds)
            guard let code = job.code else { return Alert(title: "\(job.name) stopped", body: "It ended after \(time) without an exit code.") }
            if code != 0 { return Alert(title: "\(job.name) failed", body: "Exit code \(code) after \(time).") }
            return job.seconds >= minimumSeconds ? Alert(title: "\(job.name) finished", body: "Completed in \(time).") : nil
        }
    }

    /// Problems that already existed when the app started are shown in the panel only.
    mutating func newProblems(in status: Status) -> [Alert] {
        let now = Set(status.problems)
        defer { problems = now }
        guard let before = problems else { return [] }
        return status.problems.filter { !before.contains($0) }.map { Alert(title: "\(status.name ?? "Hub") needs attention", body: $0 + ".") }
    }
}
