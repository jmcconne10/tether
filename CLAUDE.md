# Tether

Open-source (MIT) macOS app that lives in the MacBook notch and alerts the user when an AI coding
agent needs them: **waiting for input**, **asking for permission**, or **finished**. It supports
Claude Code and Google Antigravity at launch. Antigravity support is what sets Tether apart, so treat it
as equally important as Claude Code, not as an afterthought.

## How to work in this repo

- **The owner knows software and infrastructure well but is new to Swift and macOS.** Explain a Swift or
  Apple concept only when asked, or when it bears on a decision the owner has to make. Prefer small, readable
  changes over clever ones.
- **Within an approved milestone plan, work through the steps without stopping.** Pause only when the
  owner has to do something by hand (a manual check, a recording session, a settings change) or a decision
  outside the plan comes up. Stop at each milestone boundary for review, and don't start the next milestone
  without approval. Status: **M1–M10 are done** (M10 shipped Tether 0.1.1: signed, notarized, Sparkle updates, Homebrew tap).
  **M11 (phone alerts through ntfy) is parked** (2026-12-31): development is paused while the owner waits for user
  feedback, so don't resume M11 or start another milestone without the owner asking. Its plan's "Parked" section says
  why and how to resume. **M12 (desk keypad, optional USB setting) and
  M13 (tap a key to open its session) are done** and not released yet ([M12 plan](.claude/plans/2026-12-31-m12-desk-keypad.md),
  [M13 plan](.claude/plans/2026-12-31-m13-keypad-tap-to-open.md)). **M14 (the keypad over Wi-Fi) is in progress**: built and
  checked by hand, waiting only for its tests to pass on GitHub ([plan](.claude/plans/2027-01-01-m14-keypad-wifi.md)). Next are
  **M15 (iPhone app) and M16 (approve from the iPhone)**, which the owner asked for on 2027-01-01. Otherwise pick from the "Later" row of the `docs/research.md` §8 table and the M10 handoff
  in `.claude/plans/2026-12-20-m10-ship-it.md`, and add it to the table before starting.
- Prove each capability end to end, as small as possible, before building on it.
- Save plans to `.claude/plans/YYYY-MM-DD-short-slug.md`.
- Begin each session with `/milestone-start`: it reads the Status column of the `docs/research.md` §8 table and
  starts the next milestone or resumes the one in progress. End each milestone with `/milestone-wrap`, which
  marks it Done there, so conclusions land in files rather than staying in the chat.
- Keep the **Progress** section of the milestone's plan current after every step (what's done, what's next,
  deviations from the plan). It's how a fresh session resumes a milestone that's in progress.

### Milestone skill settings

`milestone-start` and `milestone-wrap` are shared skills used across projects. In this repo they use:

- **Milestone table:** the `docs/research.md` §8 table, not `MILESTONES.md`. Plan links in it are relative to
  `docs/`, e.g. `Done ([plan](../.claude/plans/<plan file>))`.
- **Plans and handoffs:** `.claude/plans/`, not `docs/plans/`.
- **Test command:** the `swift test` line under "Commands".
- **Read before planning a milestone:** its §8 row and any "in detail" section, `docs/research.md` §9,
  `docs/protocol.md`, `docs/adr/`, and `GLOSSARY.md` if it exists. Suggest `/grill-with-docs` if the milestone
  carries hard-to-reverse decisions.
- **Where conclusions go when wrapping:**
  - Verified facts (agent behavior, macOS quirks, payload fields): the relevant section of `docs/research.md`.
  - Protocol changes: `docs/protocol.md` first, then code.
  - Hard-to-reverse decisions: `docs/adr/NNNN-slug.md`, with the same bar and format as `grill-with-docs`. Ask first.
  - New domain terms: `GLOSSARY.md`, only if `grill-with-docs` conventions would add them.

## Reference projects and licensing (strict)

`reference/` is gitignored and holds two projects to learn from:

| Project | License | What we may do |
|---|---|---|
| `reference/notchi` | **GPL-3.0** | Read it and learn ideas only. **Never copy or closely paraphrase its code.** Doing so would force Tether under the GPL. |
| `reference/claude-island` | **Apache-2.0** (© 2025 Farouq Aldori) | Copying is allowed. Copied or adapted files must keep the Apache header and copyright line and carry a "modified by Tether" notice, and `THIRD_PARTY_NOTICES.md` must list them along with the Apache license text. |

When in doubt, write it fresh. Don't copy assets, names, or branding from either project.

## Architecture decisions

### 1. Hooks go through a bundled helper over a Unix socket
```
agent (Claude Code / Antigravity)
  └─ runs hook command ─▶ tether-hook (small signed Swift CLI inside Tether.app)
                             └─ Unix socket ─▶ Tether.app (listener → adapter → session store → UI)
```
- **Socket:** `~/Library/Application Support/Tether/tether.sock`. The directory is `0700` and the socket is
  `0600`. Check the peer's UID on accept. Never put the socket in `/tmp`.
- **Use a helper binary, not Python or bash.** Stock macOS may not have a working `python3`: the stub
  prompts the user to install developer tools. Both reference projects depend on Python, which is a pitfall to avoid.
- **The helper is a dumb pipe.** It reads the agent's stdin JSON, wraps it in an envelope
  (`agent`, `received_at`, host process info) and sends it. For blocking requests it waits for a reply and
  prints it to stdout. All agent-specific logic lives in the app's adapters, so behavior can change with an
  app update without touching hooks the user has already installed.
- The helper ships at `Tether.app/Contents/Helpers/tether-hook`. Hook commands use the running copy's absolute
  path, and each launch repairs that path if the app has moved. ([ADR 0005](docs/adr/0005-helper-in-app-bundle.md))
- Claude Code also supports `type: "http"` hooks. We don't use them because Antigravity only supports
  `command` hooks and one transport for every agent is simpler.

### 2. Fail open, always
Tether must never break or stall an agent.
- The hook command does nothing when the helper is missing (for example, the app was deleted):
  `f='/Applications/Tether.app/Contents/Helpers/tether-hook'; [ -x "$f" ] || exit 0; exec "$f" <agent>`
  (absolute path, single-quoted for `sh`).
- If the socket is missing or the app isn't running, exit 0 at once with no output.
- Blocking waits (permission prompts) get a timeout shorter than the agent's own hook timeout. On timeout,
  exit 0 with no decision so the agent's native prompt takes over.
- Never block an agent running in headless or print mode (`claude -p`).

### 3. One normalized event protocol, with an adapter per agent
Each agent has an adapter (`ClaudeCodeAdapter`, `AntigravityAdapter`) that turns raw hook payloads into a
`TetherEvent` (protocol `v: 1`). The adapter also translates Tether's decisions back into the agent's
output format. Adding an agent means adding an adapter and an installer, with no changes to core code.
- Session key: `"<agent>:<native session id>"`. For Claude Code that's `session_id`. For Antigravity it's
  `conversationId`, with `rootConversationId` linking subagents to their parent.
- Event kinds: `session.started`, `turn.started`, `tool.started`, `tool.finished`,
  `attention.permission`, `attention.input`, `turn.finished`, `turn.interrupted`, `turn.failed`,
  `session.ended`.
- Keep the raw payload on the event (`raw`) for debugging, and test with recorded payload fixtures.
- The full JSON Schema, the state table and the per-agent mapping tables are in `docs/protocol.md`, the source
  of truth (moved from `docs/research.md` §7 in M2).

### 4. Session state is derived in the app
States: `idle`, `working`, `needsPermission`, `needsInput`, `finished` (done but not yet seen), `ended`.
- The notch alerts on `needsPermission`, `needsInput` and `finished`. Seeing or dismissing a finished session clears its alert.
- Cleanup: drop the session on `session.ended`, when its process dies (`kill(pid, 0)`, where `EPERM`
  means it's still alive) or after it has been idle for a set time. Antigravity has no session-end hook, and the App's
  agent process outlives its conversations, so Antigravity sessions are removed after the idle timeout even while that
  process lives. A session still *working* after 10 minutes without events goes back to idle, because a cancel sends
  no hook. Subagent sessions roll up into their root (`parent_id`).
- Alerts (M7): a sound (on by default) and a macOS notification (off by default) when a row's state changes into one
  that needs the user. `AlertPolicy` decides, and stays quiet if the session's host app is frontmost with input in the
  last 60 s (per app; in Terminal also per tab, if Automation is allowed). Notification text is project, agent and state only, never prompts, commands or
  agent messages. `UNUserNotificationCenter.add` succeeds even when macOS blocks notifications, so check
  `notificationSettings()`. Rules: `docs/protocol.md` §3.

### 5. Agent facts (verified Dec 2026, re-verify when upgrading)
**Claude Code** (hooks live in `~/.claude/settings.json`; respect `CLAUDE_CONFIG_DIR`):
- Signals we use: `UserPromptSubmit`/`PreToolUse` → working. `PermissionRequest` → needs permission,
  which blocks and can be answered with `hookSpecificOutput.decision.behavior` `allow`/`deny`. Its input has
  **no `tool_use_id`**, so match replies to the connection, not to a tool id. `Notification`
  (`idle_prompt`, `agent_needs_input`, …) → needs input. `Stop` → finished. `StopFailure` → failed.
  `Interrupt` → interrupted. `SessionEnd` → ended.
- Older Claude Code versions reject unknown hook event names, so gate newer events on `claude --version`.
- Quirks (recorded Dec 2026, details in `docs/protocol.md` §4): `AskUserQuestion` arrives as `PreToolUse` +
  `PermissionRequest` + a tool-less `permission_prompt`, so treat it as needs input. Ignore
  `SubagentStart`/`SubagentStop`: an internal `SubagentStop` follows every `Stop`. `idle_prompt` doesn't
  re-alert a finished session.
- A `Stop` with only `shell` entries in `background_tasks` counts as finished, because a server may never end; a
  `subagent` entry keeps the session working.

**Antigravity** (one global file `~/.gemini/config/hooks.json` shared by the App, the IDE and the `agy` CLI; workspace
files live at `.agents/hooks.json`):
- **`docs/antigravity-decisions.md`** lists every Tether choice that depends on Antigravity's current behavior, with its
  type, reason, how to re-check it and its status. Re-check it when Antigravity updates, and keep each entry's Status
  current when work lands.
- Events: `SessionStart`, `PreToolUse`, `PostToolUse`, `PreInvocation`, `PostInvocation`, `Stop`.
  Payload fields are camelCase. Only `command` hooks are supported, with a default timeout of 30 s.
- `Stop` with `fullyIdle: true` → finished; `fullyIdle: false` → work continues in the background (no alert yet).
  `USER_CANCELED`/`ERROR` are documented but were never seen in M4: **cancel sends no hook at all**, so a
  cancelled turn stays working until the next event or the 10-minute stale timeout. A cancel during an approval prompt
  leaves the guess showing (`docs/antigravity-decisions.md` C4).
- App versions before 2.38 send no `hookEventName`, so each hook command passes `--event <name>`. Resuming a
  conversation sends no `SessionStart`.
- `PreToolUse` with `toolCall.name == "ask_question"` → needs input.
- **No hook fires when the agent is waiting for approval.** Tether infers it with a heuristic that is
  **on by default** (decided): a `PreToolUse` followed by no event at all in that conversation for
  `args.WaitMsBeforeAsync` + 1 s (fallback 11 s; ADR 0003). A deny sends no `PostToolUse`, so any later event
  clears it. The inferred event carries `attention.confidence: "inferred"`, the UI
  labels it as a guess ("probably waiting for approval"), and a setting turns it off. Every `PreInvocation` counts as
  an event. When a command goes async, the next PreInvocation arrives at `WaitMsBeforeAsync` + 0.1 s, but `Stop`
  arrives only 1.7–3.5 s later, after the guess would fire.
- Which product fired the hook comes from `host.process_chain`: `language_server` < `Antigravity` (App),
  `agy` < `Antigravity IDE Helper (Plugin)` (IDE), `agy` < a shell (CLI; `-p` = headless). `transcriptPath`
  can't tell the App from the IDE: both use `~/.gemini/antigravity/`.
- Bundle IDs are `com.google.antigravity` and `com.google.antigravity-ide`. The URL schemes are
  `antigravity://` and `antigravity-ide://`, but their routes are undocumented.
- **Malformed `hooks.json` is rejected entirely**, which silently disables all of the user's hooks.
  Tether manages one top-level named entry, `"tether"`, which keeps install and uninstall clean.
- **Don't depend on undocumented internals:** the language-server port and CSRF token in
  `~/.gemini/antigravity/daemon/hub_*.json` (stale files linger), `conversation_summaries.db`, or the
  transcript format. Use them only for clearly labeled, optional experiments.

### 6. Editing other tools' config files
Rules for every installer (Claude `settings.json`, Antigravity `hooks.json`, and future ones):
- **Auto-install, with notice (decided).** On first launch, install hooks for each agent detected. Then show a
  notice listing exactly what changed in which file, with an **Undo** button. Never install silently without
  that notice. If the user undoes or uninstalls, record it and **never reinstall automatically** for that agent.
  Re-installing is a manual action in settings.
- If the existing file doesn't parse, **refuse and leave it untouched**. Never fall back to `{}` and overwrite the file.
- Before the first change, back up the file to `~/Library/Application Support/Tether/backups/`.
- Write atomically to the symlink's real target, which handles dotfile managers, and keep the file's permissions.
- Tether's entries are `command` hooks whose command runs a file named `tether-hook` inside
  `*.app/Contents/Helpers/`, so a moved or renamed app's entries are still found. Add or remove only those
  entries and keep the user's other hooks, even when they share a matcher entry. Re-running the installer must
  be idempotent.
- Edit JSON with `OrderedJSON` (keeps key order and number spelling, prints like `JSON.stringify(v, null, 2)`),
  never `JSONSerialization`, which reorders the file.
- Uninstall must be one click and must restore the file to exactly what it was apart from Tether's entries.
  Undo and uninstall: if the file still has exactly the bytes Tether last wrote (SHA-256 in `install-state.json`),
  restore the backup, or delete the file if Tether created it. Otherwise remove only Tether's entries.
- If the user removes Tether's entries or deletes the file by hand, treat that as declined, and never add the
  entries back on launch.
- Every installer gets unit tests covering existing hooks, malformed files, symlinks and repeated installs.

### 7. Notch window
- A borderless, non-activating `NSPanel` at level `.mainMenu + 3` with `collectionBehavior`
  `[.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]` and a clear background.
  Use a fixed-size window and animate a clipped SwiftUI notch shape inside it. Set `isFloatingPanel` *before* `level`:
  it resets the level to `.floating`, and macOS then pushes the panel down below the menu bar (seen in M6).
- Notch geometry comes from public APIs only: `safeAreaInsets.top`, `auxiliaryTopLeftArea`, and
  `auxiliaryTopRightArea`. Don't use private `bezelPath` KVC, which notchi relies on.
- Clicks outside the visible shape must pass through to the menu bar, so return `nil` from `hitTest`
  outside the active rect.
- On screens without a notch, show a menu-bar-height pill at the top center. Let the user choose a display
  and rebuild the window on `didChangeScreenParametersNotification`, debounced.
- Make sure there's always a fallback. The menu bar icon is the first UI and stays as a fallback.
- Any other window Tether opens must use `level = .floating` and `orderFrontRegardless()`. An agent app launched
  in the background may be refused `activate()`, and its window then opens behind other apps' windows (seen in M3).

### 8. Jumping to a session
- `JumpPlanner` (TetherCore) decides and `JumpController` (app) carries it out. If a refinement fails, the host app still
  comes forward. The host app is the outermost regular app in `host.process_chain`.
- Terminal tabs and iTerm2 panes are selected by TTY with a fixed script run by `osascript`, off the main thread. Pass values as arguments,
  never in the script text. Address windows by `id`: a loop variable means "the nth window", and raising one reorders them.
- Never open an editor folder that might not be a window's root: that opens a new window. `cwd` follows the agent around,
  and `CLAUDE_PROJECT_DIR` is only the launch folder.
- Only the user's click may trigger the Automation prompt, never an alert.
- The helper sends allow-listed environment variables only (`HookHelper.allowedEnvironment`).

### 9. Desk keypad (optional, off by default)
- Messages and rules: `docs/protocol.md` §5. The firmware is in `~/Code/tether-keypad`, and its `tools/fake_tether.py` stands in for Tether.
- `KeypadController` (app) has the setting and watches `SessionStore`. `KeypadLink` (TetherCore) does all the USB work on its
  own thread, so a missing or stuck board can't slow anything down. Off, Tether doesn't even look for a device.
- A tapped key runs the same `JumpController.jump(to:)` as a click in the notch, and counts as the user's click. Taps that
  arrive before `hello` are dropped.
- Open only USB ID 303A:1001, and send no session data before `hello`: other Espressif boards share that ID. Never change
  DTR or RTS: turning them off restarts the board.
- The link is tested against a pseudo-terminal. Those ignore `TIOCEXCL`, so check exclusive access on the real board.
- Turn the setting off before uploading firmware or running the fake script: Tether holds the port.
- **Wi-Fi (M14, a second setting, off by default):** `KeypadWifiLink` (TetherCore) listens, and the keypad connects to it. Both links
  run at once and the keypad picks. Off, Tether opens no port and announces nothing. Setup goes over USB only, in the
  "Desk Keypad Wi-Fi" window.
- Keep TLS session reuse off: a reused session skips the key check, so a forgotten keypad could get back in.
- The shared key is in `keypad-key` in the support folder, not the Keychain: development and released copies can't read each
  other's Keychain items without a password prompt.
- macOS says nothing when Local Network access is refused: the listener is ready but never announced. Turning the access off doesn't
  affect a running copy. Programs run from a terminal are exempt, so test this in the app.

## Conventions

- **Platform:** **macOS 26+ only** (decided), so use the newest SwiftUI/AppKit APIs freely, with no
  `#available` checks for older versions. Swift 6 language mode with strict concurrency. SwiftUI for views and
  AppKit where SwiftUI can't do the job (the panel, the status item if needed).
- **Identity:** bundle ID `io.github.jmcconne10.tether` (the helper is `io.github.jmcconne10.tether.hook`). The
  support folder is `~/Library/Application Support/Tether/` (socket, backups, install records). The bundle ID is
  permanent once released.
- **App type:** agent app (`LSUIElement`, no Dock icon). **Not sandboxed**, because it has to edit
  `~/.claude` and `~/.gemini` and inspect processes. Distribute it with Developer ID signing, the hardened
  runtime, notarization, a DMG and a Homebrew cask. The owner has an Apple Developer Program membership.
  There's no Mac App Store build.
- **Dependencies:** none, apart from Sparkle 2 (auto-updates, added in M10). Use
  BSD sockets (chosen in M1: the peer-UID check needs the raw socket) and Foundation JSON. Ask before
  adding any package.
- **Privacy:** no analytics or telemetry, and no network use except Sparkle update checks and, if the user turns it on, the keypad's
  Wi-Fi on the local network. The keypad gets only the fields in `docs/protocol.md` §5, plus the Wi-Fi name, password and key during
  setup over USB. Never save or log that password, and never log the key. Never log
  prompts, tool inputs or file contents above debug level, and use `os.Logger` with `privacy: .private` for them.
- **Concurrency:** UI state lives on `@MainActor`. Socket I/O and process inspection happen off the main
  thread. Never block the main thread on a subprocess. Both the app and `TetherCore` use `nonisolated` as the
  default actor isolation (Xcode 26 defaults to `MainActor`), so mark UI types `@MainActor` explicitly.
- **Tests:** use Swift Testing (`import Testing`, `@Test`, `#expect`), not XCTest, and work test-first
  using the `tdd` skill.
- **Testability:** inject dependencies such as clock, file system, process lookup and socket path, so
  adapters, the state machine and installers can be unit tested without a real agent. Store payload
  fixtures in `TetherCore/Tests/TetherCoreTests/Fixtures/<agent>/`.
- **Layout:** testable logic lives in the local Swift package `TetherCore/`, which never imports AppKit or
  SwiftUI. The Xcode app in `Tether/` is a thin UI shell with no test target.
- **Comments:** explain *why*, especially for agent quirks. Link to the relevant doc or issue.
- **Git:** Never commit `reference/`. Use small commits with imperative messages. Branch off `main` for each milestone.

## Commands

Run from the repo root.

```sh
swift test --package-path TetherCore                       # logic tests (Swift Testing), a few seconds
xcodebuild -project Tether/Tether.xcodeproj -scheme Tether -destination 'platform=macOS' build   # the app
```

- **Run:** the owner doesn't keep the project open in Xcode, so build with the command above, then
  `open "$(xcodebuild -project Tether/Tether.xcodeproj -scheme Tether -showBuildSettings 2>/dev/null | awk -F' = ' '/ BUILT_PRODUCTS_DIR /{print $2}')/Tether.app"`.
  Quit it with `osascript -e 'quit app id "io.github.jmcconne10.tether"'`. It has no Dock icon; look for the circle in
  the menu bar. On launch it installs or repairs the Claude Code and Antigravity hooks (`~/.claude/settings.json`,
  `~/.gemini/config/hooks.json`). `~/Library/Application Support/Tether/install-state.json` records the state per agent
  (`claude-code`, `antigravity`); deleting that file makes the next launch a first install for both.
- **Send a test event:** `echo '{"hook_event_name":"Stop","session_id":"test","cwd":"/tmp/demo"}' | nc -U "$HOME/Library/Application Support/Tether/tether.sock"`
  (a bare payload needs `session_id`; real hooks run `Tether.app/Contents/Helpers/tether-hook claude-code`)
  For Antigravity, wrap the payload in an envelope:
  `echo '{"v":1,"agent":"antigravity","payload":{"hookEventName":"Stop","conversationId":"test","cwd":"/tmp/demo","fullyIdle":true}}' | nc -U "$HOME/Library/Application Support/Tether/tether.sock"`
- **Record a new agent's payloads:** a hook command ending in `tether-hook <agent> --record --event <name>` writes each
  payload to `~/Library/Application Support/Tether/recordings/<agent>/<ms>-<pid>-<event>.json` (no app needed). Raw
  recordings hold prompts: scrub before copying into `Fixtures/` (M4 plan, step 5).
- **Release:** bump `MARKETING_VERSION`, push, then tag `vX.Y.Z`; GitHub Actions builds, notarizes and publishes the DMG,
  the signed `appcast.xml` and the Homebrew cask. Secrets, local runs and key loss: `docs/releasing.md`.
- **Debug log:** `/usr/bin/log stream --level debug --predicate 'subsystem == "io.github.jmcconne10.tether"'`
  (use the full path: in zsh, `log` is a shell builtin).
