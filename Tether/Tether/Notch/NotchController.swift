import AppKit
import Observation
import SwiftUI
import TetherCore

/// Builds the notch overlay, keeps it on the right screen (CLAUDE.md decision 7), and opens and closes it on hover
/// and click.
@MainActor
@Observable
final class NotchController {
    /// Connected displays, for the menu's Display picker.
    private(set) var displays: [DisplayInfo] = []
    /// The display the overlay is on right now, if any.
    private(set) var currentDisplay: DisplayInfo?
    private(set) var preference: DisplayPreference
    /// The "Show in Notch" menu setting (on by default). Off hides the overlay; the menu bar item always stays.
    private(set) var isEnabled: Bool

    @ObservationIgnored private var panel: NotchPanel?
    @ObservationIgnored private var rebuildTask: Task<Void, Never>?
    @ObservationIgnored private var screenObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var hoverTask: Task<Void, Never>?
    /// Set when a click closes the list while the pointer is still on the notch. The shape shrinks under the pointer,
    /// which looks like a fresh hover; without this the list reopens right after closing (owner's check, 2026-12-18).
    @ObservationIgnored private var ignoreHoverUntilExit = false
    @ObservationIgnored private let store: SessionStore
    @ObservationIgnored private let jumper: JumpController
    @ObservationIgnored private let replies: PermissionReplies
    @ObservationIgnored private let model = NotchViewModel()

    /// The window is fixed and large enough for the expanded list; only the shape inside it changes.
    static let windowSize = CGSize(width: 640, height: 480)
    /// Displays reconnect in stages after sleep, so wait for the changes to settle (docs/research.md §3.1).
    private static let screenChangeDebounce: Duration = .milliseconds(500)
    private static let preferenceKey = "notchDisplay"
    static let enabledKey = "showNotch"
    /// Hover this long before the list opens, so passing the pointer over the notch on the way to the menu bar doesn't.
    private static let expandDelay: Duration = .milliseconds(300)
    /// Wait this long after the pointer leaves before closing, so a brief slip outside doesn't.
    private static let collapseDelay: Duration = .milliseconds(500)

    init(store: SessionStore, jumper: JumpController, replies: PermissionReplies) {
        self.store = store
        self.jumper = jumper
        self.replies = replies
        UserDefaults.standard.register(defaults: [Self.enabledKey: true])
        isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        preference = UserDefaults.standard.data(forKey: Self.preferenceKey)
            .flatMap { try? JSONDecoder().decode(DisplayPreference.self, from: $0) } ?? .automatic
    }

    /// Whether permission requests can be shown right now.
    var isShowing: Bool { currentDisplay != nil }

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

    func setEnabled(_ on: Bool) {
        isEnabled = on
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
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
        guard isEnabled, let display = DisplayChooser.choose(from: displays, preference: preference) else {
            currentDisplay = nil
            model.expanded = false
            panel?.orderOut(nil)
            replies.releaseAll()  // nowhere left to answer them
            return
        }
        currentDisplay = display
        let size = Self.windowSize
        let layout = NotchLayout.compute(for: display, windowSize: size)

        let container = NotchContainerView(frame: NSRect(origin: .zero, size: size))
        container.onMouseEntered = { [weak self] in self?.pointerEntered() }
        container.onMouseExited = { [weak self] in self?.pointerExited() }
        let view = NotchView(
            store: store, model: model, layout: layout,
            onVisibleSizeChange: { [weak container] visible in
                // AppKit's y axis points up: the shape hugs the top edge of the window.
                container?.activeRect = NSRect(x: (size.width - visible.width) / 2, y: size.height - visible.height,
                                               width: visible.width, height: visible.height)
            },
            onToggle: { [weak self] in self?.toggle() },
            onSelect: { [weak self] in self?.select($0) },
            onAnswer: { [replies] in replies.answer($0, with: $1) })
        let hosting = NSHostingView(rootView: view)
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)

        let panel = self.panel ?? NotchPanel(contentRect: layout.windowFrame)
        panel.contentView = container
        panel.setFrame(layout.windowFrame, display: true)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    // MARK: Hover and click (plan decision 6)

    private func toggle() {
        hoverTask?.cancel()
        model.expanded.toggle()
        ignoreHoverUntilExit = !model.expanded
    }

    /// A row was clicked: go there, and close the list so it doesn't cover what the user came to see.
    private func select(_ key: SessionKey) {
        if model.expanded { toggle() }
        jumper.jump(to: key)
    }

    private func pointerEntered() {
        hoverTask?.cancel()
        guard !model.expanded, !ignoreHoverUntilExit else { return }
        hoverTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.expandDelay)
            guard !Task.isCancelled else { return }
            self?.model.expanded = true
        }
    }

    private func pointerExited() {
        hoverTask?.cancel()
        ignoreHoverUntilExit = false
        guard model.expanded else { return }
        hoverTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.collapseDelay)
            guard !Task.isCancelled else { return }
            self?.model.expanded = false
        }
    }
}
