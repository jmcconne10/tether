import SwiftUI
import TetherCore

/// A permission request with its buttons, under its session's row in the open notch.
///
/// Two rules keep a click from approving something the user hasn't read (M9 plan, decisions 6 and 7): the allow buttons
/// work only once the whole request has been on screen, and every button ignores clicks for a moment after the card
/// appears or moves, because the list opens under the pointer.
struct PermissionCard: View {
    let request: Session.OpenRequest
    /// Requests open in this session; only the oldest is shown.
    let count: Int
    let onAnswer: (PermissionDecision) -> Void

    @State private var position = CGPoint.zero
    @State private var armedFor: ArmKey?
    @State private var hasSeenAll = false

    private struct ArmKey: Hashable {
        var id: UUID
        var x: Int
        var y: Int
    }

    private var armKey: ArmKey {
        ArmKey(id: request.id, x: Int(position.x.rounded()), y: Int(position.y.rounded()))
    }

    private static let armDelay: Duration = .milliseconds(500)
    private static let lineHeight: CGFloat = 14
    private static let maxLines = 10

    var body: some View {
        let isArmed = armedFor == armKey
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(request.toolName ?? "Tool").fontWeight(.semibold)
                Spacer()
                if !hasSeenAll {
                    Text("Scroll to read it all")
                } else if count > 1 {
                    Text("1 of \(count)")
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.white.opacity(0.6))
            .frame(height: 14)
            ScrollView {
                Text(verbatim: Self.text(for: request.request))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.containerSize.height > 0 && geometry.contentSize.height > 0
                    && geometry.visibleRect.maxY >= geometry.contentSize.height - 4
            } action: { _, atEnd in
                if atEnd { hasSeenAll = true }
            }
            .frame(height: Self.textHeight(for: request.request))
            .background(.white.opacity(0.08), in: .rect(cornerRadius: 6))
            HStack(spacing: 8) {
                ForEach(request.request.options, id: \.self) { option in
                    Button(option.title) { onAnswer(option) }
                        .buttonStyle(AnswerButtonStyle(color: option == .deny ? .red : .green))
                        .disabled(!isArmed || (option != .deny && !hasSeenAll))
                }
            }
            .frame(height: 24)
        }
        .padding(8)
        .background(.white.opacity(0.06), in: .rect(cornerRadius: 10))
        // A click beside a button must not fall through to the notch, which would close it.
        .contentShape(Rectangle())
        .onTapGesture {}
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { position = $0 }
        .task(id: armKey) {
            try? await Task.sleep(for: Self.armDelay)
            if !Task.isCancelled { armedFor = armKey }
        }
        .padding(.bottom, 8)
        .id(request.id)  // the next request starts over: unread and unarmed
    }

    /// The card's height including the gap below it. The notch shape needs it before the card is laid out.
    static func height(for request: TetherEvent.Request) -> CGFloat {
        8 + 14 + 6 + textHeight(for: request) + 6 + 24 + 8 + 8
    }

    private static func textHeight(for request: TetherEvent.Request) -> CGFloat {
        // An estimate (about 50 characters fit on a line). If it's low, the text scrolls.
        let lines = text(for: request).split(separator: "\n", omittingEmptySubsequences: false)
            .reduce(0) { $0 + max(1, ($1.count + 49) / 50) }
        return CGFloat(min(lines, maxLines)) * lineHeight + 12
    }

    /// The request, then what Always would save, so both are read before either is allowed.
    private static func text(for request: TetherEvent.Request) -> String {
        guard let rules = request.alwaysRules, let scope = request.alwaysScope else { return request.detail }
        return request.detail + "\n\n“Always” allows, for \(scope):\n" + rules.joined(separator: "\n")
    }
}

private struct AnswerButtonStyle: ButtonStyle {
    let color: Color
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(color.opacity(configuration.isPressed ? 0.8 : 0.5), in: .rect(cornerRadius: 6))
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.4)
    }
}

extension PermissionDecision {
    fileprivate var title: String {
        switch self {
        case .allow: "Allow Once"
        case .allowAlways: "Always"
        case .deny: "Deny"
        }
    }
}
