// The panel that opens under the menu bar item.

import AppKit
import Charts
import SwiftUI

struct PanelView: View {
    @ObservedObject var store: HubStore
    @ObservedObject private var floating = FloatingWindow.shared

    init(store: HubStore) { self.store = store }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.isOnline, let status = store.status {
                Header(status: status)
                Divider()
                Metrics(status: status)
                Divider()
                Lists(status: status)
            } else {
                NoStatus(store: store).frame(maxWidth: .infinity).frame(height: 200)
            }
            Divider()
            HStack {
                Button("Settings…") { SettingsWindow.show() }
                Button(floating.isOpen ? "Hide Window" : "Show Window") { floating.toggle() }
                    .help("A window with the same information that stays on top of other apps")
                Spacer()
                Button("Quit Hub") { NSApp.terminate(nil) }
            }
            .buttonStyle(.accessoryBar)
        }
        .padding(14)
        .frame(width: 340)
    }
}

/// Before the first answer, and while the server can't be reached.
struct NoStatus: View {
    @ObservedObject var store: HubStore

    var body: some View {
        if !store.hasAddress {
            ContentUnavailableView("No Server Yet", systemImage: "server.rack", description: Text("Add its address in Settings."))
        } else if store.hasTried {
            ContentUnavailableView("\(store.name) Is Offline", systemImage: "network.slash",
                                   description: Text("Check the address and that this Mac can reach the server."))
        } else {
            ProgressView().controlSize(.small)
        }
    }
}

private struct Header: View {
    let status: Status

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(status.name ?? "Hub").font(.headline)
                Spacer()
                Text("Up \(Show.duration(status.uptime))").font(.subheadline).foregroundStyle(.secondary)
            }
            Problems(status: status)
        }
    }
}

struct Problems: View {
    let status: Status

    var body: some View {
        ForEach(status.problems, id: \.self) { problem in
            Label(problem, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.orange)
        }
    }
}

// MARK: - Graphs

struct Metrics: View {
    let status: Status
    /// Width of the graphs. Nil leaves them out.
    var graph: CGFloat? = 92
    /// Lets the graphs grow into free height.
    var stretches = false

    var body: some View {
        let history = status.history
        let memory = status.memory
        VStack(spacing: 9) {
            if let gpu = status.gpu {
                MetricRow(title: "GPU", detail: gpuDetail(gpu),
                          value: Show.percent(gpu.percent), color: .green, history: history.gpu, top: 100)
                    .help(gpuHelp(gpu))
                MetricRow(title: "GPU Memory", detail: gpu.model ?? gpu.holder ?? "No model loaded",
                          value: Show.size(gpu.used), color: .purple, history: history.vram, top: 100)
                    .help("\(Show.size(gpu.used)) of \(Show.size(gpu.total))")
            }
            MetricRow(title: "CPU", detail: cpuDetail, value: Show.percent(status.cpu.percent),
                      color: .blue, history: history.cpu, top: 100)
                .help("Threads: " + status.cpu.cores.map(Show.percent).joined(separator: "  "))
            MetricRow(title: "Memory", detail: "Swap \(Show.size(memory.swapUsed))", value: Show.size(memory.used),
                      color: .teal, history: history.ram, top: 100,
                      warning: Level(memory.used / memory.total, warn: 0.85, critical: 0.95))
                .help("\(Show.size(memory.used)) of \(Show.size(memory.total)), swap \(Show.size(memory.swapUsed)) of \(Show.size(memory.swapTotal))")
            MetricRow(title: "Disk Activity", detail: "Write \(Show.rate(status.disks.map(\.write).reduce(0, +)))",
                      value: Show.rate(status.disks.map(\.read).reduce(0, +)), color: .indigo, history: history.io)
                .help(status.disks.map { "\($0.name): read \(Show.rate($0.read)), write \(Show.rate($0.write))" }.joined(separator: "\n"))
            MetricRow(title: "Network", detail: "Upload \(Show.rate(status.network.up))",
                      value: Show.rate(status.network.down), color: .cyan, history: history.net)
                .help("Tailscale: down \(Show.rate(status.network.vpnDown ?? 0)), up \(Show.rate(status.network.vpnUp ?? 0))")
        }
        .environment(\.graphStyle, GraphStyle(width: graph, stretches: stretches))
    }

    private func gpuDetail(_ gpu: Status.GPU) -> String {
        let parts = [gpu.temp.map(Show.degrees), gpu.watts.map { Show.number($0) + " W" }].compactMap { $0 }
        return parts.isEmpty ? gpu.name : parts.joined(separator: " · ")
    }

    private func gpuHelp(_ gpu: Status.GPU) -> String {
        [gpu.name, gpu.fan.map { "fan \(Show.percent($0))" }, gpu.wattLimit.map { "power limit \(Show.number($0)) W" }]
            .compactMap { $0 }.joined(separator: ", ")
    }

    private var cpuDetail: String {
        let load = "Load \(Show.number(status.cpu.load, 1))"
        guard let temp = status.cpu.temp else { return load }
        return "\(Show.degrees(temp)) · \(load)"
    }
}

private enum Level {
    case normal, warning, critical

    init(_ value: Double, warn: Double, critical: Double) {
        self = value >= critical ? .critical : value >= warn ? .warning : .normal
    }
    func color(_ normal: Color) -> Color {
        switch self {
        case .normal: return normal
        case .warning: return .orange
        case .critical: return .red
        }
    }
}

/// How the rows draw their graph. Written out by hand, because @Entry needs Xcode.
private struct GraphStyle: EnvironmentKey {
    static let defaultValue = GraphStyle(width: 92, stretches: false)
    let width: CGFloat?
    let stretches: Bool
}

private extension EnvironmentValues {
    var graphStyle: GraphStyle {
        get { self[GraphStyle.self] }
        set { self[GraphStyle.self] = newValue }
    }
}

private struct MetricRow: View {
    let title: String
    let detail: String
    let value: String
    let color: Color
    let history: [Double?]
    /// Top of the scale. Nil scales the graph to its own peak.
    var top: Double?
    var warning: Level = .normal
    @Environment(\.graphStyle) private var graph

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let width = graph.width {
                Sparkline(history: history, top: top, color: color)
                    .frame(width: width)
                    .frame(minHeight: 28, idealHeight: 28, maxHeight: graph.stretches ? .infinity : 28)
            }
            Text(value).monospacedDigit().foregroundStyle(warning.color(.primary))
                .frame(width: 76, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct Sparkline: View {
    struct Point: Identifiable {
        let id: Int
        let value: Double
    }

    let points: [Point]
    let count: Int
    let peak: Double
    let color: Color

    init(history: [Double?], top: Double?, color: Color) {
        points = history.enumerated().compactMap { index, value in value.map { Point(id: index, value: $0) } }
        count = max(history.count - 1, 1)
        peak = top ?? max(points.map(\.value).max() ?? 0, 1)
        self.color = color
    }

    var body: some View {
        Chart(points) { point in
            AreaMark(x: .value("Time", point.id), y: .value("Value", point.value))
                .foregroundStyle(LinearGradient(colors: [color.opacity(0.35), color.opacity(0.03)], startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.monotone)
            LineMark(x: .value("Time", point.id), y: .value("Value", point.value))
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                .interpolationMethod(.monotone)
        }
        .chartXScale(domain: 0...count)
        .chartYScale(domain: 0...(peak * 1.06))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .accessibilityHidden(true)
    }
}

// MARK: - Lists

private struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
    }
}

struct Lists: View {
    let status: Status

    var body: some View {
        Storage(disks: status.disks)
        if status.jobs != nil {
            Divider()
            Jobs(status: status)
        }
        if status.claude != nil || status.containers != nil {
            Divider()
            Services(status: status)
        }
    }
}

private struct Storage: View {
    let disks: [Status.Disk]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Storage")
            ForEach(disks) { disk in
                VStack(spacing: 4) {
                    HStack {
                        Text(disk.name)
                        Spacer()
                        Text("\(Show.size(disk.free)) available").foregroundStyle(.secondary).monospacedDigit()
                    }
                    ProgressView(value: min(max(disk.percent, 0), 100), total: 100)
                        .controlSize(.small)
                        .tint(Level(disk.percent, warn: 85, critical: 95).color(.accentColor))
                }
                .help("\(Show.size(disk.used)) used, \(Show.percent(disk.percent))")
            }
        }
    }
}

private struct Jobs: View {
    let status: Status
    private var jobs: [Status.Job] { status.jobs ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(text: "Jobs")
            ForEach(status.runs ?? []) { run in RunRow(run: run) }
            ForEach(jobs.prefix(6)) { job in
                ListRow(name: job.name, value: detail(job))
                    .help("CPU \(Show.percent(job.cpu)), memory \(Show.size(job.memory)), running for \(Show.duration(job.age))")
            }
            if jobs.count > 6 {
                Text("\(jobs.count - 6) more").font(.caption).foregroundStyle(.secondary)
                    .help(jobs.dropFirst(6).map(\.name).joined(separator: "\n"))
            }
            if jobs.isEmpty { Text("No Jobs Running").foregroundStyle(.secondary) }
            if let all = status.finished, let last = all.first { LastJob(job: last, now: status.time, all: all) }
        }
    }

    private func detail(_ job: Status.Job) -> String {
        if job.waiting { return "Waiting for memory" }
        let age = Show.duration(job.age)
        return job.memory > 100_000_000 ? "\(Show.size(job.memory)) · \(age)" : age
    }
}

private struct RunRow: View {
    let run: Status.Run

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(run.model ?? run.name).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("\(Show.number(run.done)) of \(Show.number(run.total))").foregroundStyle(.secondary).monospacedDigit()
            }
            if run.total > 0 { ProgressView(value: min(run.done, run.total), total: run.total).controlSize(.small) }
            if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
        }
    }

    private var detail: String {
        var parts: [String] = []
        if let passed = run.passed { parts.append("\(passed) passed") }
        if let failed = run.failed, failed > 0 { parts.append("\(failed) failed") }
        if let eta = run.eta { parts.append("About \(Show.duration(eta)) left") }
        if parts.isEmpty, !run.text.isEmpty { parts.append(run.text) }
        return parts.joined(separator: " · ")
    }
}

private struct LastJob: View {
    let job: Status.Finished
    let now: Double
    let all: [Status.Finished]

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: job.code == 0 ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(job.code == 0 ? Color.green : Color.red)
            Text(job.name).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text("\(Show.duration(now - job.end)) ago").foregroundStyle(.secondary).monospacedDigit()
        }
        .help(all.map { "\($0.name): \(result($0))" }.joined(separator: "\n"))
    }

    private func result(_ job: Status.Finished) -> String {
        guard let code = job.code else { return "stopped" }
        return code == 0 ? "finished in \(Show.duration(job.seconds))" : "failed, exit code \(code)"
    }
}

private struct Services: View {
    let status: Status
    @AppStorage(Keys.showContainers) private var showContainers = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let claude = status.claude {
                ListRow(name: "Claude", value: "\(claude.sessions) sessions · \(Show.size(claude.memory))")
                ForEach(Array(claude.claims.enumerated()), id: \.offset) { _, claim in
                    Text(claim).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(claim)
                }
            }
            if let containers = status.containers { list(containers) }
        }
    }

    private func list(_ containers: [Status.Container]) -> some View {
        DisclosureGroup(isExpanded: $showContainers) {
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(containers) { container in
                        ListRow(name: container.name, value: Show.size(container.memory), isProblem: !container.ok)
                            .help("CPU \(Show.percent(container.cpu))")
                    }
                }
                .padding(.top, 5)
            }
            .frame(height: min(CGFloat(containers.count) * 21 + 5, 152))
        } label: {
            HStack {
                Text("Containers")
                Spacer()
                Text("\(containers.count) running").foregroundStyle(.secondary)
            }
        }
    }
}

private struct ListRow: View {
    let name: String
    let value: String
    var isProblem = false

    var body: some View {
        HStack {
            Text(name).lineLimit(1).truncationMode(.middle)
            if isProblem { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            Spacer()
            Text(value).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
        }
    }
}
