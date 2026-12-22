// The floating window: the same information as the panel, always on top of other apps,
// on every desktop, and resizable in both directions.

import AppKit
import SwiftUI

@MainActor
final class FloatingWindow: ObservableObject {
    static let shared = FloatingWindow()

    @Published private(set) var isOpen = false
    private var panel: FloatingPanel?

    /// False while it is closed, fully covered or on a sleeping display.
    var isVisible: Bool { isOpen && panel?.occlusionState.contains(.visible) == true }

    func toggle() {
        if isOpen { panel?.close() } else { show() }
    }

    /// At launch: open it again if it was open when the app quit.
    func restore() {
        if UserDefaults.standard.bool(forKey: Keys.floatingOpen) { show() }
    }

    private func show() {
        let panel = self.panel ?? FloatingPanel(frameName: "HubFloatingWindow")
        panel.onClose = { [weak self] in self?.setOpen(false) }
        self.panel = panel
        panel.orderFrontRegardless()
        setOpen(true)
        HubStore.shared.refresh()
    }

    private func setOpen(_ open: Bool) {
        isOpen = open
        UserDefaults.standard.set(open, forKey: Keys.floatingOpen)
    }
}

/// A panel that floats above other apps and never takes the keyboard from them.
private final class FloatingPanel: NSPanel {
    var onClose: (() -> Void)?

    /// `frameName` is where macOS remembers the size and place.
    init(frameName: String) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 320, height: 420),
                   styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        title = "Hub"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true

        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        allowsToolTipsWhenApplicationIsInactive = true
        isOpaque = false
        backgroundColor = .clear
        minSize = NSSize(width: 200, height: 100)

        let titleBar = max(frame.height - contentLayoutRect.height, 20)
        let inset = (standardWindowButton(.closeButton)?.frame.maxX ?? 20) + 8
        let background = NSVisualEffectView()
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        let host = FirstClickHostingView(rootView: FloatingView(store: HubStore.shared, titleBar: titleBar, titleInset: inset))
        host.sizingOptions = []   // the window decides the size, not the content
        host.frame = background.bounds
        host.autoresizingMask = [.width, .height]
        background.addSubview(host)
        contentView = background

        if !setFrameUsingName(frameName), let screen = NSScreen.main?.visibleFrame {
            setFrameTopLeftPoint(NSPoint(x: screen.maxX - frame.width - 16, y: screen.maxY - 16))
        }
        setFrameAutosaveName(frameName)
    }

    override func close() {
        super.close()
        onClose?()
    }
}

/// Reacts to the first click, also while another app is in front.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Content

private struct FloatingView: View {
    @ObservedObject var store: HubStore
    let titleBar: CGFloat
    let titleInset: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(store.name).fontWeight(.semibold)
                Spacer()
                if store.isOnline, let status = store.status {
                    Text("Up \(Show.duration(status.uptime))").foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
            .lineLimit(1)
            .padding(.leading, titleInset)
            .padding(.trailing, 12)
            .frame(height: titleBar)

            if store.isOnline, let status = store.status {
                GeometryReader { space in
                    // Enough height: the graphs grow into it. Not enough: it scrolls.
                    ViewThatFits(in: .vertical) {
                        FloatingContent(status: status, width: space.size.width)
                        ScrollView {
                            FloatingContent(status: status, width: space.size.width)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(width: space.size.width, height: space.size.height, alignment: .top)
                }
            } else {
                NoStatus(store: store).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .ignoresSafeArea()
        .progressViewStyle(SteadyBar())
    }
}

/// macOS draws its own progress bars gray in a window that is not focused, and this one never is.
private struct SteadyBar: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(.tint).frame(width: space.size.width * (configuration.fractionCompleted ?? 0))
            }
        }
        .frame(height: 6)
    }
}

/// One column, or two when the window is wide. A very narrow window has no graphs.
private struct FloatingContent: View {
    let status: Status
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !status.problems.isEmpty { Problems(status: status).lineLimit(nil) }
            if width >= 600 {
                HStack(alignment: .top, spacing: 14) {
                    metrics(column: (width - 53) / 2)
                    Divider()
                    VStack(alignment: .leading, spacing: 10) { Lists(status: status) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                metrics(column: width - 24)
                Divider()
                Lists(status: status)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    private func metrics(column: CGFloat) -> some View {
        Metrics(status: status, graph: column < 270 ? nil : max(70, column * 0.4 - 32), stretches: true)
            .frame(maxWidth: .infinity)
    }
}
