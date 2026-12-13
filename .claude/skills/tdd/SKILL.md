---
name: tdd
description: Test-first red→green loop for Tether's testable Swift logic using Swift Testing (`import Testing`, `@Test`, `#expect`) run with `swift test` or `xcodebuild test`. Covers agent hook JSON parsing in the adapters (ClaudeCodeAdapter, AntigravityAdapter), the session state machine, hook config install/uninstall merging (settings.json, hooks.json), and the local Unix-socket event server and tether-hook helper. Use when implementing or fixing any of that logic, when the user says "TDD", "test first" or "red-green", or when adding an agent adapter or installer. Not for NSPanel, notch or SwiftUI view work, which is verified by hand.
---

# Test-driven development (Tether)

TDD is a red → green loop: write one failing test, watch it fail, write just enough code to pass it,
watch it pass. **Before any implementation code, the user sees a failing test run.** No exceptions.

## Framework: Swift Testing

Use **Swift Testing** (`import Testing`), not XCTest, for all new tests:

- It ships with the Swift 6 toolchain and Xcode 16 or later, and it runs under both `swift test` and
  `xcodebuild test`.
- A failed `#expect` prints the values of each sub-expression, for example
  `Expectation failed: (state → .working) == .finished`, so a red run explains itself.
- `@Test(arguments:)` runs one test over a table of inputs. That fits fixture-driven adapter tests:
  one test, many recorded payloads.
- It's async-native and works with Swift 6 strict concurrency, and you can mark a test or suite
  `@MainActor` to test main-actor state.
- Tests run in parallel by default. That catches hidden shared state (a shared temp directory, a
  global socket path) early.

XCTest is only needed for UI tests (XCUITest) and `measure {}` performance tests, and both are out of
scope here. The two frameworks can live in the same target if that's ever needed.

Quick syntax: `@Suite struct SessionStoreTests { … }` groups tests. `@Test("readable behavior name") func x()`
declares one. `#expect(a == b)` checks a value and lets the test continue. `try #require(x)` unwraps or stops
the test. `#expect(throws: SomeError.self) { … }` checks for an error.

## Where tests live and how to run them

Keep the testable logic in a local Swift package (for example `TetherCore`) that **doesn't import
AppKit or SwiftUI**. The Xcode app target depends on that package. Then `swift test` builds and runs
the logic tests in seconds without building the app. If the project doesn't have this layout yet,
propose it to the user and don't create it without approval, because it's a milestone decision.

```sh
swift test                                          # whole package
swift test --filter SessionStateMachineTests        # one suite
swift test --filter "SessionStateMachineTests/stopWithFullyIdleFinishes"   # one test
xcodebuild test -scheme Tether -destination 'platform=macOS'               # tests in the Xcode project
```

`swift test` exits non-zero when a test fails. Failed lines start with `✘` and passing lines with `✔`.
When this file and the `Commands` section of `CLAUDE.md` disagree, follow `CLAUDE.md`.

## What gets test-driven (the seams)

A **seam** is the public interface a test drives, so the test sees behavior without reaching inside.
Before writing tests for a piece of work, list the seams you plan to test, each with one line on what
it catches and what it misses, and **get the user's agreement**.

1. **Event parsing: the adapters.** Raw hook JSON (stdin) in, `TetherEvent` out, and Tether's decision
   in, agent output JSON out. Drive these from recorded fixtures in `Tests/Fixtures/<agent>/`. Cases:
   every event kind, unknown or new fields (they must be tolerated), missing fields, camelCase versus
   snake_case, `Stop` with `fullyIdle` and each `terminationReason`, `ask_question`, and a
   `PermissionRequest` with no `tool_use_id`.
2. **Session state machine.** A sequence of events plus an injected clock and process lookup in, the
   states out: `idle`, `working`, `needsPermission`, `needsInput`, `finished`, `ended`. Cases: a seen
   `finished` alert clears, the idle timeout (an Antigravity session has no end hook), `kill(pid, 0)`
   returning `ESRCH` versus `EPERM` (still alive), subagents linking through `rootConversationId`, and
   events arriving out of order.

   **Antigravity's guess that it's waiting for approval** is on by default. A `PreToolUse` that gets no
   `PostToolUse` with the same `toolCall.id` within a threshold becomes `attention.permission` with
   `attention.confidence: "inferred"`. M4 measures the threshold, so tests pass it in as a parameter
   instead of hard-coding it, and advance the injected clock past it or not. Cases:
   - The threshold passes with no `PostToolUse` → `needsPermission`, marked inferred.
   - A matching `PostToolUse` arrives before the threshold → no alert.
   - A matching `PostToolUse` arrives after the alert → back to `working`.
   - A `PreToolUse` with `toolCall.name == "ask_question"` → `needsInput` right away, marked reported,
     with no threshold.
   - With the setting turned off → never inferred, however long the wait.
   - A `Stop` clears any pending guess, both a timer that hasn't fired and an alert that's showing.
3. **Hook config installers.** File bytes in, file bytes out, run against a temporary directory or an
   injected file system. Cases: the user's existing hooks are kept, including hooks that share a
   matcher entry; a malformed file is refused **and left byte-for-byte unchanged**; a symlink's real
   target is written and the symlink survives; file permissions are kept; installing twice is
   idempotent; uninstall restores the exact original bytes apart from Tether's entries; a backup is
   written before the first change; `CLAUDE_CONFIG_DIR` is respected.

   Hooks install automatically on first launch, followed by a notice with **Undo**. Inject the support
   folder (in production, `~/Library/Application Support/Tether/`, where backups and install records
   are kept) as a temporary directory. Cases:
   - Undo restores the exact original bytes.
   - Once an undo or uninstall is recorded, the auto-install on the next launch does nothing for that
     agent and leaves the file untouched.
   - The notice's list of changes is built from the actual before and after file content, so it can't
     disagree with what was written. The test compares it with the bytes on disk.
   - Auto-install skips an agent whose config file is malformed, leaves that file untouched, and reports
     the skip, while still installing for the other agents.
4. **Local event server and the `tether-hook` helper** (`io.github.jmcconne10.tether.hook`). In
   production the socket is `~/Library/Application Support/Tether/tether.sock`. Tests inject a per-test
   temporary directory instead, so they never touch the real one. Cases: the directory is `0700` and the socket is `0600`; an envelope survives a round
   trip; a blocking request gets its reply on the same connection; a timeout gives exit 0 with no
   decision; with no app or socket, the helper exits 0 with empty stdout (run the built helper binary
   with a fixture on stdin). Two things to know:
   - A Unix socket path can be at most 104 bytes on macOS (`sun_path[104]` in `<sys/un.h>`). `$TMPDIR` is
     already about 49 bytes long, so keep test directory names short.
   - Checking a connection from a *different* user can't be done in a unit test. Test the check as a pure
     function, and list the real cross-user case for manual verification.

Expected values must come from an independent source: the agent's documented or recorded payload,
the rules in `CLAUDE.md`, the schema and mapping tables in `docs/protocol.md` (or in
`docs/research.md` §7 until `protocol.md` exists in M2), or a hand-written literal. Never use the adapter's own output as the
expected value. Before committing a fixture recorded from a real session, **scrub** real prompts,
file paths and usernames out of it.

## What is not test-driven

These are **verified by hand, not test-driven**: the `NSPanel` itself, its window level and
collection behavior, notch shape and animation, click-through and `hitTest`, the status item,
Spaces and full-screen behavior, and multiple displays and hot-plugging. For this work:

- Pull any pure calculation out into a function and test that. For example, notch geometry: given
  `safeAreaInsets.top` and the auxiliary top-left and top-right areas, compute the panel frame. That
  function goes through the TDD loop.
- For the rest, write a short manual checklist in the milestone plan: the steps, what you expect to
  see, and which display setups to try. Ask the user to run it, and record the result.

## The loop (one slice at a time)

For each behavior, in order:

1. **Write one test** for one behavior, at an agreed seam. Name it for *what* happens, for example
   `@Test("Stop with fullyIdle marks the session finished")`.
2. **Make it compile and fail on the assertion.** In Swift, a test that calls a type that doesn't exist
   doesn't compile, and **a compile error doesn't count as the red run.** Add the smallest stub that
   compiles, such as a function that returns an obviously wrong value or throws a `notImplemented`
   error. Don't use `fatalError()`, because it crashes the whole test process.
3. **Run it and show the user the red run.** In a message, before you write any implementation, show
   the exact command and the `✘` lines verbatim:
   ```
   $ swift test --filter SessionStateMachineTests/stopWithFullyIdleFinishes
   ✘ Test "Stop with fullyIdle marks the session finished" recorded an issue at SessionStateMachineTests.swift:12:5: Expectation failed: (state → .working) == .finished
   ```
   Check that it fails **for the reason you expect**. If it fails for any other reason (a crash, a fixture
   that won't load, the wrong assertion), fix the test and run it again before going on.
4. **Write the minimum implementation** that makes this test pass. Don't add anything for tests you
   haven't written yet.
5. **Run it and show the green run**, then run the whole suite to check nothing else broke.
6. Go back to step 1 for the next behavior.

Rules:

- **Never weaken or delete a test to get to green.** If the test itself was wrong, say so explicitly,
  explain why, and fix the test as its own visible step.
- **Work in vertical slices**: one test, then its implementation, then the next test. Don't write all the
  tests up front. A batch of tests written in advance checks imagined behavior instead of real behavior.
- **Refactor only on green**, as a separate step after the slice, with the suite green before and after.
  Refactoring isn't part of the red → green loop.
- **Bug fix:** reproduce the bug as a failing test first (show the red run), then fix it.

## Test doubles: inject what you don't control

Replace only real system boundaries: the clock, the file system, process lookup, the socket path and
environment variables such as `CLAUDE_CONFIG_DIR`. Put each one behind a small protocol and pass it in.
Don't mock Tether's own types.

```swift
protocol ProcessLookup: Sendable {            // `Sendable`: safe to share across concurrency domains
    func isAlive(pid: Int32) -> Bool
}

struct FakeProcessLookup: ProcessLookup {
    var alive: Set<Int32>
    func isAlive(pid: Int32) -> Bool { alive.contains(pid) }
}

@Test("A session whose process died is ended")
func deadProcessEndsSession() {
    var store = SessionStore(clock: FixedClock(now: .t0), processes: FakeProcessLookup(alive: []))
    store.apply(.fixture("claude-code/session-start"))
    store.sweep()
    #expect(store.state(for: "claude-code:abc") == .ended)
}
```

- A fake must behave like the real dependency, according to its docs or a recorded sample. If it
  doesn't, the test passes against behavior that never happens in practice.
- Don't use `sleep` in tests. Move an injected clock forward instead. For truly async work such as
  sockets, await it with a timeout so a hang fails the test instead of stalling the run.

## Anti-patterns to catch

- **Tied to the implementation:** the test checks private state or call counts, or breaks after a
  refactor that didn't change behavior.
- **Tautological:** the expected value is computed the same way the code computes it, so the test can
  never fail.
- **Out of scope:** tests that drive AppKit windows. That work is verified by hand.

---
<sub>Adapted from the `tdd` skill (including its `tests.md` and `mocking.md`) in
[mattpocock/skills](https://github.com/mattpocock/skills) (MIT, © 2026 Matt Pocock); modified by Tether.
See `LICENSE` in this folder.</sub>
