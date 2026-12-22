// The item in the menu bar. It is drawn as a template image, so macOS colours it
// like every other menu bar icon (light, dark, tinted, selected).

import AppKit
import SwiftUI

enum BarItem: String, CaseIterable, Identifiable {
    case cpu, gpu, vram, ram, temperature, network, run

    var id: String { rawValue }
    var key: String { "bar." + rawValue }
    var isOnByDefault: Bool { self != .temperature && self != .network }

    var title: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .vram: return "GPU Memory"
        case .ram: return "Memory"
        case .temperature: return "GPU Temperature"
        case .network: return "Network"
        case .run: return "Progress of Long Runs"
        }
    }

    /// Caption and value in the menu bar, or nil when there is nothing to show.
    func text(for status: Status) -> (caption: String, value: String)? {
        switch self {
        case .cpu: return ("CPU", Show.percent(status.cpu.percent))
        case .gpu: return status.gpu.map { ("GPU", Show.percent($0.percent)) }
        case .vram: return status.gpu.map { ("VRAM", Show.number($0.used / 1_073_741_824, 1)) }
        case .ram: return ("RAM", Show.number(status.memory.used / 1_073_741_824, 1))
        case .temperature: return status.gpu?.temp.map { ("TEMP", Show.degrees($0)) }
        case .network: return ("NET", Show.rate(status.network.down + status.network.up))
        case .run: return status.runs?.first.map { ("RUN", "\(Show.number($0.done))/\(Show.number($0.total))") }
        }
    }
}

@MainActor
struct BarContent {
    var parts: [(caption: String, value: String)] = []
    var symbol: String?
    var compact: Bool

    init(status: Status?, isOffline: Bool) {
        let defaults = UserDefaults.standard
        compact = defaults.bool(forKey: Keys.compact)
        if let status {
            parts = BarItem.allCases.filter { defaults.bool(forKey: $0.key) }.compactMap { $0.text(for: status) }
            if !status.problems.isEmpty { symbol = "exclamationmark.triangle.fill" }
        } else if isOffline {
            symbol = "network.slash"
        }
        if parts.isEmpty, symbol == nil { symbol = "server.rack" }
    }

    var key: String { "\(compact)|\(symbol ?? "")|" + parts.map { $0.caption + $0.value }.joined(separator: "|") }

    func render() -> NSImage {
        let renderer = ImageRenderer(content: BarView(content: self))
        renderer.scale = 2
        let image = renderer.nsImage ?? NSImage(systemSymbolName: "server.rack", accessibilityDescription: nil) ?? NSImage()
        image.isTemplate = true
        image.accessibilityDescription = "Hub. " + parts.map { "\($0.caption) \($0.value)" }.joined(separator: ", ")
        return image
    }
}

private struct BarView: View {
    let content: BarContent

    var body: some View {
        HStack(spacing: content.compact ? 7 : 10) {
            if let symbol = content.symbol {
                Image(systemName: symbol).font(.system(size: 13, weight: .medium))
            }
            ForEach(Array(content.parts.enumerated()), id: \.offset) { _, part in
                if content.compact {
                    VStack(alignment: .leading, spacing: -1) {
                        Text(part.caption).font(.system(size: 7.5, weight: .semibold)).opacity(0.7)
                        Text(part.value).font(.system(size: 11, weight: .medium)).monospacedDigit()
                    }
                    .frame(minWidth: 25, alignment: .leading)
                } else {
                    HStack(spacing: 4) {
                        Text(part.caption).opacity(0.65)
                        Text(part.value).monospacedDigit()
                    }
                    .font(.system(size: 13))
                }
            }
        }
        .foregroundStyle(.black)
        .fixedSize()
        .frame(height: 22)
    }
}
