/// The user's answer to a permission request (docs/protocol.md §3). "No answer" isn't a decision: the app just closes the
/// connection and the agent's own prompt decides.
public enum PermissionDecision: String, Sendable, Codable {
    case allow
    case allowAlways = "allow_always"
    case deny
}
