import AppKit
import Observation
import SwiftUI
import TetherCore

/// Builds the notch overlay and keeps it on the right screen (CLAUDE.md decision 7).
@MainActor
@Observable
final class NotchController {
    /// Connected displays, for the menu's Display picker.
    private(set) var displays: [DisplayInfo] = []
    /// The display the overlay is on right now, if any.
    private(set) var currentDisplay: DisplayInfo?
    private(set) var preference: DisplayPreference

    @ObservationIgnored private var panel: NotchPanel?
    @ObservationIgnored private var rebuildTask: Task<Void, Never>?
    @ObservationIgnored private var screenObserver: (any NSObjectProtocol)?

    /// The window is fixed and large enough for the expanded list; only the shape inside it changes.
    static let windowSize = CGSize(width: 640, height: 300)
    /// Displays reconnect in stages after sleep, so wait for the changes to settle (docs/research.md §3.1).
    private static let screenChangeDebounce: Duration = .milliseconds(500)
    private static let preferenceKey = "notchDisplay"
    /// Extra width either side of the physical notch, so the spike shape is visible past it (replaced in step 4).
    private static let spikeWingWidth: CGFloat = 30

    init() {
        preference = UserDefaults.standard.data(forKey: Self.preferenceKey)
            .flatMap { try? JSONDecoder().decode(DisplayPreference.self, from: $0) } ?? .automatic
    }

    func start() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRebuild() }
        }
        rebuild()
    }

    func setPreference(_ preference: DisplayPreference) {
        self.preference = preference
        if let data = try? JSONEncoder().encode(preference) {
            UserDefaults.standard.set(data, forKey: Self.preferenceKey)
        }
        rebuild()
    }

    private func scheduleRebuild() {
        rebuildTask?.cancel()
        rebuildTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.screenChangeDebounce)
            guard !Task.isCancelled else { return }
            self?.rebuild()
        }
    }

    /// Reads the screens, picks one and moves the single panel there. Never creates a second panel.
    private func rebuild() {
        displays = NSScreen.screens.compactMap { DisplayInfo(screen: $0) }
        guard let display = DisplayChooser.choose(from: displays, preference: preference) else {
            currentDisplay = nil
            panel?.orderOut(nil)
            return
        }
        currentDisplay = display
        let size = Self.windowSize
        let layout = NotchLayout.compute(for: display, windowSize: size)
        let shape = layout.notchSize
        let shapeSize = CGSize(width: shape.width + 2 * Self.spikeWingWidth, height: shape.height)

        let container = NotchContainerView(frame: NSRect(origin: .zero, size: size))
        // AppKit's y axis points up: the shape hugs the top edge of the window.
        container.activeRect = NSRect(x: (size.width - shapeSize.width) / 2, y: size.height - shapeSize.height,
                                      width: shapeSize.width, height: shapeSize.height)
        let hosting = NSHostingView(rootView: SpikeNotchView(shapeSize: shapeSize))
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)

        let panel = self.panel ?? NotchPanel(contentRect: layout.windowFrame)
        panel.contentView = container
        panel.setFrame(layout.windowFrame, display: true)
        panel.orderFrontRegardless()
        self.panel = panel
    }
}

/// Spike only: a shape at the notch that changes color on click, to show which clicks land on it.
private struct SpikeNotchView: View {
    let shapeSize: CGSize
    @State private var clicked = false

    var body: some View {
        UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
            .fill(clicked ? Color.green : Color.orange)
            .frame(width: shapeSize.width, height: shapeSize.height)
            .onTapGesture { clicked.toggle() }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
