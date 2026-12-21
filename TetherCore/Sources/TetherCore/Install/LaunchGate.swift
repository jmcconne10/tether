/// Decides, at launch, whether this copy of Tether may run and touch hooks (M10 plan, key decisions 10 and 12).
///
/// Hook commands store the absolute path of the copy that installed them (ADR 0005), so two cases would point them at
/// the wrong place:
/// - **Another copy is already running** (a dev build next to the installed one, or Tether opened twice). This copy
///   can't listen on the socket, so hooks repaired to point at it would reach nobody.
/// - **This copy runs from the DMG.** Either straight from the mounted, read-only disk image, or translocated (App
///   Translocation: Gatekeeper runs a quarantined app that hasn't been moved from a random read-only folder). Both
///   paths vanish, and the hooks would silently stop working.
public enum LaunchGate {
    public enum Decision: Equatable, Sendable {
        case run
        /// Say "Tether is already running" and quit, touching nothing.
        case quitAlreadyRunning
        /// Offer to move to Applications. Until then, install and repair no hooks.
        case moveToApplications

        public var mayTouchHooks: Bool { self == .run }
    }

    /// - Parameters:
    ///   - volumeIsReadOnly: from `URLResourceValues.volumeIsReadOnly` for the bundle. True for a mounted DMG.
    ///   - anotherCopyIsRunning: the socket listener reported `alreadyRunning`.
    public static func decide(bundlePath: String, volumeIsReadOnly: Bool, anotherCopyIsRunning: Bool) -> Decision {
        if anotherCopyIsRunning { return .quitAlreadyRunning }
        // A writable /Volumes/... path is an external drive, which is a fine place for apps; only read-only or
        // translocated copies are temporary. The translocation folder name is what macOS shows in the path; there's no
        // public API to ask (SecTranslocate isn't in the SDK headers).
        if volumeIsReadOnly || bundlePath.contains("/AppTranslocation/") { return .moveToApplications }
        return .run
    }
}
