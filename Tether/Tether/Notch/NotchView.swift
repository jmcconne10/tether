import SwiftUI
import TetherCore

/// Whether the notch overlay is open. Owned by `NotchController`, which drives it from hover and clicks.
@MainActor
@Observable
final class NotchViewModel {
    var expanded = false
}

/// The visible notch: a black shape hanging from the top of the screen that grows out of the physical notch.
///
/// Collapsed (M6 plan decision 3): nothing to show → exactly the notch, so it looks untouched; something working → a
/// faint outline around the notch; something new needs you → for a few seconds, the most urgent state's icon and color
/// on the left and the count on the right (dimmed when it's only a guess), then a thin outline in that color around
/// the notch. Expanded: the session list, one row per session.
struct NotchView: View {
    let store: SessionStore
    let model: NotchViewModel
    let layout: NotchLayout
    /// Tells the controller which part of the window is visible, for click-through and hover (decision 7).
    let onVisibleSizeChange: (CGSize) -> Void
    let onToggle: () -> Void
    let onSelect: (SessionKey) -> Void
    let onAnswer: (UUID, PermissionDecision) -> Void

    /// Wings beside the notch cover the menu titles of apps with long menus (seen in Xcode, 2026-12-21), so they show
    /// only for `wingsDuration` after something new needs the user. Otherwise a thin outline around the notch says the same.
    @State private var showWings = false
    @State private var hideWingsTask: Task<Void, Never>?
    static let wingsDuration: Duration = .seconds(5)

    var body: some View {
        let rows = store.sortedSessions
        let summary = NotchSummary(rows: rows)
        let size = Self.visibleSize(summary: summary, rows: rows, expanded: model.expanded, showWings: showWings,
                                    layout: layout)
        let radius = model.expanded ? 18 : layout.notchSize.height / 3
        ZStack(alignment: .top) {
            NotchShape(radius: radius)
                .fill(.black)
                .frame(height: model.expanded ? size.height : layout.notchSize.height)
            if !model.expanded, !showWings, let color = Self.outlineColor(summary: summary) {
                NotchOutline(radius: radius + Self.outlineWidth / 2, lineWidth: Self.outlineWidth)
                    .stroke(color, style: StrokeStyle(lineWidth: Self.outlineWidth, lineCap: .butt))
                    .frame(width: layout.notchSize.width + 2 * Self.outlineWidth,
                           height: layout.notchSize.height + Self.outlineWidth)
                    .transition(.opacity)
            }
            if model.expanded {
                ExpandedList(rows: rows, onSelect: onSelect, onAnswer: onAnswer, topInset: layout.notchSize.height)
                    .transition(.opacity.animation(.easeOut(duration: 0.15).delay(0.1)))
            } else if showWings {
                CollapsedWings(summary: summary, notchSize: layout.notchSize)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        // Fully transparent when there's nothing to say on a screen without a notch: a black pill on its own would
        // just be clutter. Over a real notch the black shape blends in anyway.
        .opacity(Self.isHidden(summary: summary, expanded: model.expanded, layout: layout) ? 0 : 1)
        .contentShape(Rectangle())
        .onTapGesture(perform: onToggle)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(model.expanded ? .spring(response: 0.4, dampingFraction: 0.8)
                                  : .spring(response: 0.45, dampingFraction: 1), value: size)
        .onChange(of: size, initial: true) { _, new in onVisibleSizeChange(new) }
        .onChange(of: summary) { old, new in
            if new.announcesNewAlert(after: old) {
                showWings = true
                hideWingsTask?.cancel()
                hideWingsTask = Task { @MainActor in
                    try? await Task.sleep(for: Self.wingsDuration)
                    if !Task.isCancelled { showWings = false }
                }
            } else if new.topState == nil {
                hideWingsTask?.cancel()
                showWings = false
            }
        }
    }

    static let wingWidth: CGFloat = 34
    static let outlineWidth: CGFloat = 2.5
    static let expandedWidth: CGFloat = 420
    static let rowHeight: CGFloat = 40

    /// How big the visible shape is in each state. The window is fixed; only this changes.
    static func visibleSize(summary: NotchSummary, rows: [Session], expanded: Bool, showWings: Bool,
                            layout: NotchLayout) -> CGSize {
        let notch = layout.notchSize
        if expanded {
            let cards = rows.compactMap(\.openRequests.first).map { PermissionCard.height(for: $0.request) }.reduce(0, +)
            let height = notch.height + 10 + CGFloat(max(rows.count, 1)) * rowHeight + cards + 10
            return CGSize(width: max(expandedWidth, notch.width),
                          height: min(height, NotchController.windowSize.height - 4))
        }
        if summary.topState != nil, showWings { return CGSize(width: notch.width + 2 * wingWidth, height: notch.height) }
        if outlineColor(summary: summary) != nil {
            return CGSize(width: notch.width + 2 * outlineWidth, height: notch.height + outlineWidth)
        }
        return notch
    }

    /// The outline around the notch: the most urgent state's color (dimmed for a guess), or a faint white while working.
    static func outlineColor(summary: NotchSummary) -> Color? {
        if let state = summary.topState { return state.color.opacity(summary.topIsGuess ? 0.55 : 1) }
        if summary.isWorking { return .white.opacity(0.35) }
        return nil
    }

    static func isHidden(summary: NotchSummary, expanded: Bool, layout: NotchLayout) -> Bool {
        !layout.hasNotch && !expanded && summary.topState == nil && !summary.isWorking
    }
}

/// Square top corners (it hangs from the screen edge), rounded bottom corners.
private struct NotchShape: Shape {
    var radius: CGFloat
    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius).path(in: rect)
    }
}

/// The notch's sides and bottom, without the top edge (that's the screen edge). Drawn just outside the black shape.
private struct NotchOutline: Shape {
    var radius: CGFloat
    var lineWidth: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: lineWidth / 2, dy: 0)
        let bottom = r.maxY - lineWidth / 2
        var path = Path()
        path.move(to: CGPoint(x: r.minX, y: r.minY))
        path.addArc(tangent1End: CGPoint(x: r.minX, y: bottom), tangent2End: CGPoint(x: r.maxX, y: bottom), radius: radius)
        path.addArc(tangent1End: CGPoint(x: r.maxX, y: bottom), tangent2End: CGPoint(x: r.maxX, y: r.minY), radius: radius)
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        return path
    }
}

private struct CollapsedWings: View {
    let summary: NotchSummary
    let notchSize: CGSize

    var body: some View {
        HStack(spacing: 0) {
            // ZStack, not Group: an empty Group drops out of the layout along with its frame. With no count on the
            // right, the left wing then took both wings' width and its icon slid behind the notch (seen 2026-12-19).
            ZStack {
                if let state = summary.topState {
                    Image(systemName: state.symbolName)
                        .foregroundStyle(state.color.opacity(summary.topIsGuess ? 0.55 : 1))
                }
            }
            .frame(maxWidth: .infinity)
            // The physical notch: nothing can be drawn there.
            Color.clear.frame(width: notchSize.width)
            ZStack {
                if summary.topState != nil {
                    Text("\(summary.needsYouCount)")
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .font(.system(size: 13, weight: .semibold))
        .frame(height: notchSize.height)
    }
}

private struct ExpandedList: View {
    let rows: [Session]
    let onSelect: (SessionKey) -> Void
    let onAnswer: (UUID, PermissionDecision) -> Void
    let topInset: CGFloat

    var body: some View {
        // Ages are recomputed every 30 s while the list is open.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            ScrollView {
                VStack(spacing: 0) {
                    if rows.isEmpty {
                        Text("No active sessions")
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(height: NotchView.rowHeight)
                    }
                    ForEach(rows, id: \.key) { session in
                        SessionRow(session: session, now: context.date) { onSelect(session.key) }
                        if let request = session.openRequests.first {
                            PermissionCard(request: request, count: session.openRequests.count) {
                                onAnswer(request.id, $0)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .padding(.horizontal, 12)
            .padding(.top, topInset + 10)
            .padding(.bottom, 6)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

/// One session. Clicking it jumps to it and marks it as seen. Opening the list doesn't count
/// as seeing anything (open question 1, decided 2026-12-18).
private struct SessionRow: View {
    let session: Session
    let now: Date
    let onClick: () -> Void

    var body: some View {
        Button(action: onClick) {
            HStack(spacing: 10) {
                Image(systemName: session.state.symbolName)
                    .foregroundStyle(session.state.color.opacity(session.attentionIsInferred ? 0.55 : 1))
                    .font(.system(size: 16))
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.projectName)
                        .foregroundStyle(.white)
                        .font(.system(size: 13, weight: .semibold))
                    Text("\(session.title) · \(session.agentLabel)")
                        .foregroundStyle(.white.opacity(0.6))
                        .font(.system(size: 11))
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                Text(session.age(at: now))
                    .foregroundStyle(.white.opacity(0.5))
                    .font(.system(size: 11).monospacedDigit())
            }
            .frame(height: NotchView.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
