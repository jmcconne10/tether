# Minimum macOS is 26

- **Status:** Accepted
- **Date:** 2026-12-13

Tether's deployment target sets which Mac users can install it and which SwiftUI and AppKit APIs we
can use without `#available` checks. Both reference apps target macOS 15 (notchi 15.0, claude-island
15.6). We decided that **Tether requires macOS 26 or later.**

We're trading a smaller audience, only Macs already on macOS 26, for the newest SwiftUI and AppKit
APIs and the current system look, with no availability checks or fallback code paths. For a
one-person learning project, having a single code path matters more than reaching the widest audience.
macOS 26 is the last release that supports Intel Macs, so whether to ship a universal or Apple-silicon-only
build is still an open question.

## Considered options

- **macOS 14** (originally recommended): the widest audience, and the lowest version with `@Observable`.
  Rejected because it means availability checks and older APIs everywhere.
- **macOS 15:** matches the reference apps. Rejected for the same reasons on a smaller scale.
- **macOS 26:** chosen.

Details: [docs/research.md §9](../research.md#9-decisions-from-review-2026-12-13)
