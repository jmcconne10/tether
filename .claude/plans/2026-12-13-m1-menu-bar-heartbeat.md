# M1: Menu bar heartbeat (plan)

- **Date:** 2026-12-13
- **Branch:** `m1-menu-bar-heartbeat` (off `main`)
- **Source:** `docs/research.md` §8 (M1 row and "M1 in detail"), §9 decisions, ADR 0004
- **Status:** Proposed, waiting for review

## Goal

A menu-bar-only Tether app listens on `~/Library/Application Support/Tether/tether.sock`. Two hand-added
Claude Code hooks (`UserPromptSubmit`, `Stop`) pipe their JSON into the socket with macOS's built-in `nc -U`.
The menu bar icon switches between **idle**, **working** and **done**.

**Done when** (from §8): typing a prompt in Claude Code turns the icon to *working*. When Claude finishes it
turns to *done*. Quitting Tether doesn't disturb Claude (no errors, no noticeable delay).

**Out of scope:** installer, `tether-hook` helper, notch, persistence, multiple sessions, the `TetherEvent`
protocol (M2), and Antigravity (M4 and M5).

## Pre-check already done

macOS `nc` exits about 20 ms after stdin reaches EOF when talking to a Unix socket, so it doesn't keep the
connection open. If the socket is missing it fails at once, and `2>/dev/null; exit 0` hides the error.
The §8 hook command is safe as written.

## Key decisions in this plan

1. **BSD sockets plus `DispatchSource`, not Network.framework.** CLAUDE.md requires checking the peer's
   UID on accept. That needs the raw file descriptor (`getpeereid()`), and `NWConnection` has no public way
   to give us one. The BSD version is about 120 lines, and every step maps to a well-documented POSIX call.
2. **Socket permissions.** Create the directory with mode `0700` (and tighten it if it already exists),
   then `bind()` and `chmod(0600)` the socket. The short gap between bind and chmod is harmless because nobody
   else can get into a `0700` directory. We don't use `umask`, because it applies to the whole process and
   would race with other threads.
3. **Stale socket and a second instance.** At startup, if the socket file exists, try to `connect()` to it.
   If that works, another Tether is already running (for example a Release build alongside a Debug run
   from Xcode). Don't take over its socket: log it and show "Another Tether is running" in the menu. If the
   connect fails, the file is stale, so delete it and bind. On quit, close the socket and delete the file.
4. **Reading safely.** Accept one connection at a time on a private serial queue. Read until EOF with a
   1 MiB cap and a 2 s receive timeout (`SO_RCVTIMEO`), so a misbehaving client can't hold the listener.
   That's enough for M1. M9 (blocking permission replies) will need concurrent connections.
5. **Status rules.** `UserPromptSubmit` → `working`. `Stop` → `done`. Unknown events are ignored, and so is
   anything that isn't valid JSON (logged at debug level). `done` stays until the next prompt or until you
   choose **Mark as seen** in the menu, which sets it back to `idle`.
6. **Lifecycle.** A small `AppDelegate`, bridged in with `@NSApplicationDelegateAdaptor`, starts the
   listener in `applicationDidFinishLaunching` and cleans up in `applicationWillTerminate`. (Revised in
   step 2: tests run from the `TetherCore` package, not inside the app, so no test-host check is needed.)
7. **Privacy.** We log only the event name. The payload, which includes your prompt for
   `UserPromptSubmit`, is never logged above debug level, and then with `privacy: .private`.

## Files

_Revised in step 2: testable logic lives in a local Swift package, `TetherCore` (agreed with the owner,
following the `tdd` skill). The Xcode `TetherTests` target was removed._

```
TetherCore/                     ← local Swift package; no AppKit or SwiftUI imports
  Package.swift
  Sources/TetherCore/
    HookMessage.swift           Decodable { hookEventName }
    AppState.swift              @Observable @MainActor; Status enum; apply(_:)
    SocketListener.swift        BSD socket, perms, peer UID, accept/read loop
    SupportPaths.swift          ~/Library/Application Support/Tether paths (injectable)
  Tests/TetherCoreTests/
    HookMessageTests.swift
    AppStateTests.swift
    SocketListenerTests.swift   real socket in a temp dir: perms, round trip, stale file, live socket
Tether/                         ← Xcode app, created by the wizard (step 1); depends on TetherCore
  Tether.xcodeproj
  Tether/
    TetherApp.swift             @main App + MenuBarExtra scene
    AppDelegate.swift           starts/stops the listener
README.md                       manual hook setup for M1
.gitignore                      + xcuserdata/, DerivedData/, .DS_Store, *.xcuserstate, .build/
```

**Seams (agreed):** `HookMessage(json:)`; `AppState.apply(_:)` / `markSeen()`;
`SocketListener(path:onMessage:)` against a real socket in a temp dir. The peer-UID check is tested as
a pure function `isAllowedPeer(peerUID:ownUID:)`; a real cross-user connection is a known gap.

## Steps (one small commit each)

1. **Create the Xcode project. You do this, following my checklist, because learning the wizard and build
   settings is part of the milestone.** File ▸ New ▸ Project ▸ macOS ▸ App. Product Name `Tether`,
   Organization Identifier `io.github.jmcconne10`, Interface SwiftUI, Language Swift, Testing System
   **Swift Testing**, Storage None. Save into the repo root and **untick "Create Git repository"**. Then
   in the target's build settings: macOS Deployment Target 26.0, Swift Language Version 6,
   **App Sandbox = No**, "Application is agent (UIElement)" (`INFOPLIST_KEY_LSUIElement`) = YES, Signing
   Team = your Developer team (automatic signing). I then verify everything with
   `xcodebuild -showBuildSettings` and fix up `.gitignore`.
2. **`TetherCore` package + `HookMessage`, test first.** Decode `{"hook_event_name": "Stop", …}` with extra fields, a missing field
   and invalid JSON. (Concept: `Codable`, `CodingKeys`, `JSONDecoder`.)
3. **`AppState`, test first.** Status transitions, unknown events and Mark as seen. (Concepts:
   `@Observable`, `@MainActor`, enums.)
4. **`SocketListener`, test first** against a socket in a temp dir: directory `0700`, socket `0600`, a
   message round trip, stale-file replacement, refusing to take over a live socket, and the 104-byte
   `sun_path` length limit. (Concepts: calling C APIs from Swift and unsafe pointers, `DispatchSource`,
   `Sendable` and why this class is `@unchecked Sendable` (all of its state is confined to one serial
   queue), `getpeereid`.)
5. **UI wiring.** `MenuBarExtra` with an SF Symbol per status (`circle` idle, `circle.dotted` working,
   `checkmark.circle.fill` done), a status line, the time of the last event, Mark as seen, and Quit. The
   `AppDelegate` bridge and the hop from the listener's queue to the main actor. (Concepts: the SwiftUI App
   lifecycle, `Scene`, `LSUIElement`, the AppKit bridge.) Verified by hand.
6. **README and manual hook setup.** You add the snippet below to `~/.claude/settings.json` yourself. It
   currently has no `hooks` key, so nothing has to be merged. Claude Code reads hooks when a session starts,
   so open a new `claude` session afterwards.
   ```json
   "hooks": {
     "UserPromptSubmit": [{ "hooks": [{ "type": "command",
       "command": "nc -U \"$HOME/Library/Application Support/Tether/tether.sock\" 2>/dev/null; exit 0" }] }],
     "Stop": [{ "hooks": [{ "type": "command",
       "command": "nc -U \"$HOME/Library/Application Support/Tether/tether.sock\" 2>/dev/null; exit 0" }] }]
   }
   ```
7. **End-to-end check** (the "done when" list):
   - With Tether running, a prompt sets *working* and finishing sets *done*.
   - Quit Tether, run a prompt, and see no hook errors and no delay. Also time the hook command by hand when
     the socket is missing, when it's stale, and when Tether is running.
   - Run `claude -p "say hi"` (headless) and confirm it isn't slowed down.
   - `ls -l` shows the directory is `drwx------` and the socket is `srw-------`.
8. **`/milestone-wrap`:** fill in the CLAUDE.md Commands section (build, test, run), update the status, and
   write the handoff for M2.

**Commands (added to CLAUDE.md in step 8):**
- Logic tests: `swift test --package-path TetherCore`
- App build: `xcodebuild -project Tether/Tether.xcodeproj -scheme Tether -destination 'platform=macOS' build`

## Concepts you'll meet (each explained when it first comes up)

Xcode projects, targets, schemes and build settings · the generated Info.plist and `LSUIElement` · App Sandbox
vs. the hardened runtime vs. code signing · the SwiftUI `App`/`Scene` lifecycle and `MenuBarExtra` ·
`@NSApplicationDelegateAdaptor` · `@Observable` · `@MainActor`, Swift 6 strict concurrency and `Sendable` ·
`Codable` · calling POSIX socket APIs from Swift (`sockaddr_un`, `withUnsafe…` pointers) · `DispatchSource` ·
`os.Logger` privacy levels · Swift Testing (`@Test`, `#expect`).

## Risks and open points

- **Test host.** No longer an issue: tests run from the package, not inside the app. Listener tests
  still use their own short temp path.
- **Hooks fire for every Claude session.** That includes the one building Tether, so the icon will react
  while we work. That's fine for M1 and makes a handy demo. Handling several sessions comes in M2.
- **`nc` is a stopgap.** It sends no envelope or host info. M3 replaces it with `tether-hook`.

## Step 7 results (2026-12-16)

Claude Code 2.1.345, Debug build.

| Check | Result |
|---|---|
| Menu icon idle → working → done, Mark as Seen | Pass (owner, by hand, using `nc` test messages) |
| Real hooks reach Tether (`claude -p`) | Pass: log shows `Received UserPromptSubmit` then `Received Stop`, 1.4 s apart |
| Hook command, Tether running | exit 0, no output, 0.022 s |
| Hook command, Tether crashed (stale socket after `kill -9`) | exit 0, no output, 0.022 s; relaunch replaced the stale socket |
| Hook command, Tether quit (socket removed on quit) | exit 0, no output, 0.026 s |
| `claude -p` with Tether quit | Works, no errors; 3.6 s vs 4.0 s running (model time dominates) |
| Permissions | Folder `drwx------`, socket `srw-------` |
| Interactive session drives the icon | Pending: owner to confirm by eye |

Notes:
- `plutil -lint` can't validate JSON (it only checks property lists). The README now uses `JSON.parse` via `osascript`.
- In zsh, `log` is a shell builtin; use `/usr/bin/log stream` to read Tether's debug log.
- Hooks were added to `~/.claude/settings.json` by Claude with the owner's OK; the original is at
  `~/.claude/settings.json.bak`.

## Handoff (2026-12-16)

**State:** Tether runs as a menu-bar-only app (Debug build) that listens on
`~/Library/Application Support/Tether/tether.sock`. Hand-added `nc` hooks in `~/.claude/settings.json` make the icon go
*working* on `UserPromptSubmit` and *done* on `Stop`, and Mark as Seen clears *done*. 22 Swift Testing tests in
`TetherCore` pass (`swift test --package-path TetherCore`), and the app builds.

**"Done when" check:**

| Criterion | Status | Evidence |
|---|---|---|
| Typing a prompt turns the icon to *working* | Met; the visual from a real prompt was not confirmed in words | The real `UserPromptSubmit` reached Tether (debug log). Status rules are unit-tested. *Working* was seen from an `nc` test message. |
| When Claude finishes, it changes to *done* | Met | The owner saw the checkmark after a real Claude turn ended in this session |
| Quitting Tether doesn't disturb Claude | Met | `claude -p` ran fine with Tether quit. The hook took ~20 ms with exit 0 and no output whether Tether was running, crashed or quit. |

**Open issues:**
- The owner could quickly confirm, by eye, that a real prompt turns the icon dotted. The log proves the event arrives.
- A connection from a *different* user can't be unit-tested. `isAllowedPeer` is tested as a pure function and the real
  cross-user case remains a gap.
- `SocketListener.start()` called twice on the same instance would leak the first socket. The app calls it once.
  Add a guard when the listener is next touched.

**Deferred:**
- Per-session tracking (several Claude sessions at once currently share one icon), more hook events, fixtures → **M2**.
- Installer and `tether-hook` helper → **M3**. **The M3 installer must also remove the hand-added `nc` entries** in
  `~/.claude/settings.json`. They don't contain the helper path, so the "identify Tether's entries by helper path"
  rule won't find them. The original file is backed up at `~/.claude/settings.json.bak`.
- Handling concurrent connections (the listener serves one client at a time with a 2 s read timeout) → **M9**.
- A shared Xcode scheme file for CI → **M10**.

**Starter prompt for M2:**

```
Start milestone M2 from docs/research.md §8 ("Protocol + Claude adapter + many sessions"). Read CLAUDE.md,
docs/research.md §7, §8 and §9, docs/adr/, and the Handoff section of
.claude/plans/2026-12-13-m1-menu-bar-heartbeat.md first. Plan before writing any code: give me the plan, save it
to .claude/plans/, and wait for my approval. Use the tdd skill and keep testable logic in the TetherCore package.
Work on a new branch off main (merge or rebase m1-menu-bar-heartbeat first if it isn't merged yet).
```
