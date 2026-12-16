# Tether — Phase 1 research

*December 2026. Covers two reference apps, Google Antigravity's integration points, a proposed
architecture and event protocol, and an MVP plan. No app code has been written yet.*

Reference snapshots studied (cloned into the gitignored `reference/`):

| Project | Commit | Last activity | Size (Swift, incl. tests) |
|---|---|---|---|
| [sk-ruban/notchi](https://github.com/sk-ruban/notchi) | `ae571be` | 2026-12-13 (active, v1.3.4) | ~67k lines, ~110 test files |
| [farouqaldori/claude-island](https://github.com/farouqaldori/claude-island) | `10f1d24` | 2026-04-20 (quiet; app now branded "Vibe Notch") | ~16k lines, no tests |

Local environment checked: Claude Code 2.1.345, Antigravity App 2.9.1 (`com.google.antigravity`),
Antigravity IDE 2.10.0 (`com.google.antigravity-ide`).

---

## 0. Key findings (read this first)

1. **Licenses differ sharply.** notchi is **GPL-3.0**: learn from it, never copy from it. claude-island
   is **Apache-2.0**: copying is allowed with attribution. See §1.
2. **Both apps use the same basic pipeline.** It runs Claude Code hook → script → Unix domain socket → app. Both scripts
   are Python, which is fragile on a stock Mac. Tether should use a small compiled helper instead.
3. **notchi is the better engineering reference.** Its settings.json editing is careful and well tested, it
   abstracts agents as providers (Claude, Codex, Devin), and its socket security is sound. claude-island has a
   data-loss bug in settings editing, ships analytics tied to the Mac's hardware UUID, and depends on
   `yabai` for jumping back to the terminal.
4. **Antigravity has an official hooks system** (`~/.gemini/config/hooks.json`) with `SessionStart`,
   `PreToolUse`, `PostToolUse`, `PreInvocation`, `PostInvocation` and `Stop` events. So "finished" and
   "asking a question" are cleanly detectable. **"Waiting for approval" is not:** no hook fires for it, so
   it has to be inferred. That is the main open research item.
5. **Antigravity support alone may not set Tether apart.** At least two products already claim it:
   [Lumo](https://discuss.ai.google.dev/t/show-tell-lumo-native-macos-notch-companion-for-antigravity-cli-gemini/186720)
   (open source, CLI-focused) and [Vibe Island](https://vibeisland.app/antigravity/). What can set Tether apart is
   *quality*: covering App, IDE and CLI, an honest approval-wait signal, safe installs, and an open protocol.
6. **Claude Code's hooks have grown.** There are now 34 events, including `Interrupt`, `StopFailure` and
   `Notification` types like `agent_needs_input`. That removes the need for the transcript-file
   watching both references do to detect Esc-interrupts.

---

## 1. Licenses: what they permit

### notchi — GNU GPL v3.0
- **Permits:** using, studying, modifying and redistributing the code, *provided any work that includes or is
  derived from it is distributed under the GPL-3.0 too*, with source available. This is "copyleft."
- **For Tether (MIT):** copying notchi code, even translated or lightly reworded, would make Tether a
  derivative work and force it under the GPL. **Rule: read it to learn ideas and approaches, write our own
  code from scratch, and never copy or transcribe it.** Copyright covers expression, not ideas. "Use a
  Unix socket in Application Support with 0600 permissions" is an idea; their `SocketServer.swift` is expression.
- notchi bundles third-party assets (Pierre icons under Apache-2.0 and Lucide under ISC, per
  `docs/third-party-licenses.md`). These don't matter to us because we won't use their assets.

### claude-island — Apache License 2.0 (Copyright 2025 Farouq Aldori)
- **Permits:** use, modification and redistribution, including inside an MIT project, and grants a patent license.
- **Obligations if we copy or adapt a file:** (a) include a copy of the Apache-2.0 license; (b) keep the copyright
  and license notices in the copied files; (c) add a prominent notice to any file we changed saying it was
  modified; (d) reproduce the NOTICE file if there is one. **There is none** in this repo.
- **Practical rule:** we may copy, but we'll mostly *write fresh*, because much of its code has the issues
  listed in §5. If we do copy something, keep the header, add "Modified by Tether contributors, <year>",
  and list it in a `THIRD_PARTY_NOTICES.md` together with the license text.

*(This is a practical reading, not legal advice.)*

---

## 2. Side-by-side comparison

| Area | notchi | claude-island |
|---|---|---|
| Agents | Claude Code, OpenAI Codex, Devin (provider adapters) | Claude Code only |
| Notch window | `NSPanel`, level `.mainMenu + 3`, custom `hitTest` click-through | `NSPanel`, same level; toggles `ignoresMouseEvents` and uses global mouse monitors |
| Notch geometry | Public `safeAreaInsets` / `auxiliaryTop*Area` **plus private `bezelPath` (KVC)** for the exact shape | Public APIs only |
| No-notch screens | Pill 224 pt wide × menu-bar height | Pill 224 × 38 pt |
| Hook script | Bash wrapper + inline `/usr/bin/python3 -I` | Python file run with `python3` from `PATH` |
| Script location | `~/Library/Application Support/Notchi/hooks/notchi-hook.sh` | `~/.claude/hooks/claude-island-state.py` |
| Transport | Unix socket `~/Library/Application Support/Notchi/notchi.sock` (dir 0700, socket 0600) | Unix socket `/tmp/claude-island.sock` (0600) |
| settings.json edit | Upsert in place, refuses unparseable files, atomic, follows symlinks, keeps permissions | Parse failure → treats file as `{}` and **overwrites it**; non-atomic write |
| Install consent | Auto on first launch (with a toggle per provider) | Auto on every launch |
| Uninstall | Yes, prunes only its own hook commands | Yes, prunes its own commands |
| Session key | `provider:session_id` | `session_id` |
| Cleanup | `SessionEnd`, process liveness (`kill(pid,0)`, handles `EPERM`), user-set idle retirement | `SessionEnd`, `kill(pid,0)` every few seconds (ignores `EPERM`) |
| Approve/deny | Yes: allow once / allow + remember / deny; also answers `AskUserQuestion` | Yes: allow / deny over socket; tmux keystroke fallback |
| Jump back | Activates the terminal *app* by walking the process tree; deep links for Codex/Devin apps | Needs `yabai` (third-party window manager) for window focus; tmux pane targeting |
| Notifications | No system banners; notch animation, sound, haptics | No system banners; notch "bounce" and sound |
| Sound rules | Per-session 2 s cooldown, quiet when terminal is frontmost, interactive sessions only | Skip if that session's terminal or tmux pane is focused |
| Min macOS | 15.0 | 15.6 |
| Sandbox | Off (hardened runtime on) | Off (hardened runtime on) |
| Dependencies | Sparkle | Sparkle, Mixpanel, swift-markdown |
| Tests | Extensive (XCTest, CI workflow) | None |
| Release | GitHub Actions on tag: sign → notarize → DMG → Sparkle EdDSA sign → appcast | Local shell scripts: same steps, appcast pushed to a website repo |
| Homebrew cask | None found in the repo | None found in the repo |
| Telemetry | None found in what I read; optional usage and "emotion analysis" features call external APIs with the user's credentials | **Mixpanel, identified by hardware UUID**, on launch |

---

## 3. Deep dive by topic

A few macOS terms used throughout:
- **`NSWindow` / `NSPanel`:** AppKit's window classes. A *panel* is a lightweight auxiliary window that can float
  above others and need not activate its app.
- **Window level:** a z-order layer. `.mainMenu` is the menu bar's layer, so `.mainMenu + 3` sits above it.
- **Activation policy `.accessory` / `LSUIElement`:** the app has no Dock icon or app menu, like a menu bar utility.
- **SwiftUI inside AppKit:** both apps host SwiftUI views in an `NSHostingView` inside an AppKit panel, because
  SwiftUI alone can't make a borderless, click-through window over the menu bar.

### 3.1 The notch window

**Shared panel setup (both apps).** Both create an `NSPanel` subclass with:
- `styleMask: [.borderless, .nonactivatingPanel]`: no title bar, and clicking it does not steal focus from your editor.
- `isFloatingPanel = true`, `becomesKeyOnlyIfNeeded = true`, `canBecomeKey = true`, `canBecomeMain = false`.
  It can take keyboard input (text fields, Esc) but never becomes the app's "main" window.
- `level = .mainMenu + 3`: drawn above the menu bar so it can cover the notch area.
- `collectionBehavior = [.fullScreenAuxiliary, .stationary, .canJoinAllSpaces, .ignoresCycle]`. It shows on every
  Space (virtual desktop) and alongside full-screen apps, doesn't move during Space switches, and is skipped by Cmd-`.
- Clear background, `isOpaque = false`, `hasShadow = false`, `isMovable = false`.

**The trick both use:** the *window* is a large, fixed, transparent rectangle at the top of the screen. The visible
"notch" is a SwiftUI shape clipped inside it that grows and shrinks. Animating a SwiftUI shape is smooth and cheap,
while resizing a window every frame is not.

**Finding the notch's size and position.** Both use public `NSScreen` APIs (macOS 12+):
- `safeAreaInsets.top > 0` means "this screen has a notch", and the value is the notch height.
- `auxiliaryTopLeftArea` / `auxiliaryTopRightArea` are the usable menu-bar strips on either side of the notch, so
  `notchWidth = screen.width − left.width − right.width` (both add +4 pt, a value inherited from the "boring.notch" project).
- The notch is always horizontally centered: `x = screen.midX − width/2`, `y = screen.maxY − height`.
  AppKit's y-axis points *up* from the bottom-left of the main display, which trips up newcomers.
- notchi also reads the private `bezelPath` property through key-value coding to trace the exact rounded shape of the
  physical notch, then sanity-checks the result and falls back if it looks wrong. It's clever, but a private API can break or
  vanish in any macOS update. **Tether: public APIs only.**

**Click-through, so the menu bar still works under the big transparent window:**
- *claude-island* sets `ignoresMouseEvents = true` while closed and watches the mouse with **global event monitors**
  (`NSEvent.addGlobalMonitorForEvents`, which observes events going to other apps). When the cursor is over the notch,
  it opens the panel and flips `ignoresMouseEvents = false`. When open, clicks on empty areas are re-posted
  as synthetic `CGEvent`s to the windows behind. That re-posting computes coordinates from `NSScreen.main`, which is
  wrong on multi-display setups.
- *notchi* puts a custom root view (`NotchHitTestView`) in the panel whose `hitTest` returns `nil` outside the
  currently visible shape, so AppKit passes those clicks through to whatever is behind. It uses **tracking areas**
  (AppKit's hover-region API) for enter and exit, with a 300 ms hover-to-expand delay and a 500 ms collapse delay. It's
  simpler and needs no event re-posting. **Tether should copy this idea, not the code.**

**Expand and collapse animation.** Both use SwiftUI spring animations keyed to an "expanded" state:
- claude-island: open `spring(response: 0.42, dampingFraction: 0.8)`, close `spring(response: 0.45, dampingFraction: 1.0)`,
  `matchedGeometryEffect` to morph icons between the closed and open layouts, and a short "bounce" when a session
  needs attention.
- notchi: separate springs for expanding, collapsing and hovering, with content fading in after a short delay.
- Panel size depends on the content: claude-island uses fixed sizes per view (list 480×320, chat up to 600×580), and notchi
  scales with screen height.

**No notch (older Macs, external displays).** Both pick a screen: by default the built-in display
(`CGDisplayIsBuiltin`), otherwise `NSScreen.main`, or a user choice remembered by display ID and name. When the
chosen screen has no notch, they draw a fake notch-like pill centered at the top: notchi uses 224 pt × menu-bar
height (`frame.maxY − visibleFrame.maxY`), claude-island uses 224 × 38. Both rebuild the window on
`NSApplication.didChangeScreenParametersNotification`, and claude-island debounces that by 0.5 s because displays reconnect in
stages after sleep.

### 3.2 Getting events out of Claude Code

**Mechanism.** Claude Code runs user-configured **hooks** (shell commands) at lifecycle events and passes a JSON
payload on stdin. Both apps register a command hook for most events in `~/.claude/settings.json`:

```json
{ "hooks": { "Stop": [ { "hooks": [ { "type": "command", "command": "…/notchi-hook.sh" } ] } ],
             "PreToolUse": [ { "matcher": "*", "hooks": [ { "type": "command", "command": "…" } ] } ] } }
```

Events registered. notchi: `UserPromptSubmit, SessionStart, PreToolUse, PostToolUse, PermissionRequest, PreCompact,
Stop, SubagentStart, SubagentStop, SessionEnd`. claude-island adds `Notification`, and, **gated on `claude --version`**,
`PostToolUseFailure, PostCompact, StopFailure, PermissionDenied`. Older Claude Code versions reject unknown event names in
settings, so version-gating is a good idea.

**Transport.** Both open a **Unix domain socket**: a local-only, file-path-addressed socket. No network port,
and file permissions control who can connect. The hook script connects, writes one JSON message and either
closes the connection (fire-and-forget) or waits for a reply (permission requests).
- notchi: socket in `~/Library/Application Support/Notchi/` (directory forced to 0700, socket 0600). It falls back
  to `~/.notchi/` if the path exceeds the 104-byte `sun_path` limit. The script checks the socket exists *and is
  owned by the user* (`[ -S … ] && [ -O … ]`) before connecting, so another account can't plant a fake one.
- claude-island: `/tmp/claude-island.sock`, chmod 0600, created with `unlink` + `bind`. `/tmp` is shared by all users,
  which makes it the weaker choice.
- Server side, both use a GCD `DispatchSource` read source on the listening socket (an event callback when a client
  connects) and a short poll loop (0.5 s) to read the payload.

**What the scripts add.** claude-island runs `ps` to find the parent process's TTY (for focus and tmux). notchi reads
the process table only on a few events, finds the `claude` process ID, detects headless `claude -p` runs (and then never
blocks them), trims large tool inputs to 2000 characters, and forwards `agent_id` for subagents.

**Installing without breaking existing settings.** This is where the two differ most.
- *notchi* (good):
  - It parses settings.json. **If parsing fails it refuses to write** and logs instead.
  - For each event, it updates its own entry in place if found, otherwise appends a new matcher entry. It never touches other hooks.
  - Its entries are identified by the substring `notchi-hook.sh` in the command.
  - Writes are atomic (`Data.write(options: .atomic)`, which writes a temp file and then renames it), go to the
    final target of any symlink chain (so dotfile managers keep working), and preserve the file's permissions.
  - The hook command itself is guarded: `f="$HOME/…/notchi-hook.sh"; [ -x "$f" ] || exit 0; exec "$f"`. If
    the app is deleted, Claude Code keeps working silently.
  - It handles extra Claude accounts (`~/.claude-*` directories) and leaves a shim at an old script path for migrations.
- *claude-island* (risky):
  - It strips its own entries everywhere and re-appends them.
  - If settings.json can't be parsed, **it starts from an empty object and overwrites the file**, which destroys the
    user's settings.
  - It writes non-atomically.
  - It doesn't guard the command, so if the app is removed, every hook invocation errors.

**Interrupts and history.** Both watch Claude's transcript JSONL (`~/.claude/projects/…/<session>.jsonl`) with file
system events, to detect Esc-interrupts (no hook fired for that before) and to show chat history. Claude Code now has
an `Interrupt` hook event (§4.1), so Tether doesn't need transcript parsing for state.

### 3.3 Session tracking

- **claude-island:**
  - An explicit state machine, `SessionPhase`: `idle`, `processing`, `waitingForInput`,
    `waitingForApproval(context)`, `compacting`, `ended`, with a `canTransition(to:)` check that rejects invalid transitions.
  - Sessions are keyed by `session_id`.
  - Cleanup: remove on `SessionEnd`, plus a periodic check that the recorded PID is still alive using
    `kill(pid, 0)`, which sends no signal and only tests existence.
- **notchi:**
  - Sessions are keyed by `ProviderSessionKey` (`"claude:<id>"`, `"codex:<id>"`), which keeps agents apart even if IDs collide.
  - The state is a sprite "task" (`idle, working, waiting, compacting, sleeping`) plus session data.
  - Subagents are tracked by `agent_id`, and the `Stop` payload's `background_tasks` list is used to drop subagents whose
    `SubagentStop` was missed.
  - Cleanup:
    - `SessionEnd`.
    - Process liveness, which correctly treats `EPERM` as alive.
    - A user-chosen "sleep retirement" (30 min to 24 h, or never) that removes long-idle sessions. A session
      comes back if it sends another event.
- **Both** keep state in memory only, and history is rebuilt from transcripts. Neither persists sessions across app restarts.

### 3.4 Approving and denying permissions from the notch

Claude Code's **`PermissionRequest`** hook fires when it is about to show a permission dialog. If the hook prints
the following JSON (with exit code 0), Claude Code takes that as the answer and skips its own prompt:

```json
{ "hookSpecificOutput": { "hookEventName": "PermissionRequest",
    "decision": { "behavior": "allow", "updatedInput": { … }, "updatedPermissions": [ … ] } } }
```
To deny instead, use `"behavior": "deny", "message": "…", "interrupt": false`.

How the apps do it:
1. The hook script connects to the socket, sends the request, and **keeps the connection open**, waiting for a reply.
2. The app stores the open client socket in a "pending" table, shows Allow/Deny in the notch, and when you click,
   writes the decision JSON back and closes the socket.
3. The script prints the reply to stdout and exits. On timeout or no reply it prints nothing, and Claude Code falls back
   to its normal terminal prompt.

Details:
- *claude-island* keys the pending table by `tool_use_id`. `PermissionRequest` payloads **don't include `tool_use_id`**
  (confirmed in the docs), so it caches IDs from the preceding `PreToolUse` in a FIFO keyed by session, tool and input,
  which is fragile. Separately, for tmux sessions it can "approve" by typing `1`/`2`/`n` into the pane with
  `tmux send-keys`. Keystroke injection like this is brittle.
- *notchi* keys by its own request ID, offers **Allow once / Allow and don't ask again / Deny**, and builds
  `updatedPermissions` from the payload's `permission_suggestions` (preferring a `localSettings` rule). It also answers
  `AskUserQuestion` by putting the chosen answers into `updatedInput.answers`. It waits only for interactive sessions,
  for up to 290 s (Claude's default hook timeout is 600 s).

**Lesson for Tether:** the open connection itself identifies the request, so no ID matching is needed.

### 3.5 Jumping back to the right terminal, app or tab

- *notchi*:
  - It walks up the process tree from the agent's PID using `proc_pidinfo` (a libproc call that returns a process's
    parent PID).
  - It stops at the first ancestor whose bundle ID is a known terminal or editor: Terminal, iTerm2, Ghostty, Warp,
    kitty, WezTerm, VS Code, Cursor, Windsurf, Zed, JetBrains IDEs and others.
  - It then calls `NSRunningApplication.activate()`, which brings that **app** forward but not the specific window or tab.
  - For desktop agents it opens deep links (`codex://threads/<id>`, `devin://session/<id>`).
- *claude-island*: focusing a specific window requires **yabai** (a third-party tiling window manager with its own
  setup). With tmux it can target the right pane. Without yabai, the jump button does nothing.
- **Gap and opportunity:** neither focuses the right *tab*. Tether can do better:
  - For Terminal.app and iTerm2, use AppleScript or Apple Events to find the tab whose `tty` matches the session's TTY.
    This needs the macOS "Automation" permission prompt.
  - For VS Code–based editors, open the workspace folder with the editor's CLI.
  - For tmux, use `tmux select-window/select-pane`.

### 3.6 macOS notifications and sounds

- Neither uses the system notification center (`UNUserNotificationCenter` banners). Attention comes from the notch
  animating open or "bouncing" plus a sound.
- Sounds: `NSSound(named:)` with system sounds ("Glass", "Ping" and so on). notchi also allows custom files via
  `AVAudioPlayer`.
- Suppression rules worth copying as ideas:
  - Don't chime if the user is already looking at that session's terminal. notchi checks whether the frontmost
    app is a terminal. claude-island checks whether that session's own terminal or tmux pane is frontmost.
  - A per-session cooldown so you get one chime per burst (notchi: 2 s).
  - Never chime for headless or `-p` runs.
- notchi also uses trackpad haptics (`NSHapticFeedbackManager`) on hover.
- Tether could offer optional system banners, which are useful when the screen with the notch isn't visible. That
  needs the app to ask for notification permission.

### 3.7 Project structure, dependencies, macOS version, sandboxing

- Both are single Xcode projects (`.xcodeproj`) with one app target and Swift Package Manager dependencies. Neither uses
  a separate Swift package for core logic. (Tether does, from M1 on: the local package `TetherCore`.)
- **Toolchain facts observed while building M1** (2026-12-13 to 16, Xcode 26.4.1, macOS 26.4):
  - Xcode 26's New Project wizard defaults: App Sandbox **on**, deployment target = the current OS (26.4),
    Swift 5 language mode, **Default Actor Isolation = MainActor**, Approachable Concurrency on, and a bundle ID
    built from the product name (capital "T"). It also creates a git repo inside the folder unless you untick it.
    Tether changes all of these except Approachable Concurrency.
  - Xcode 26 projects use folder-synchronized groups, so `project.pbxproj` doesn't list source files.
    Without a saved scheme, Xcode and `xcodebuild` generate one automatically.
  - macOS `nc -U <socket>` exits about 20 ms after stdin reaches EOF. It doesn't keep the connection open, and
    it fails at once if the socket is missing or stale. That makes it a safe stopgap hook transport.
  - On macOS, a socket returned by `accept()` inherits `O_NONBLOCK` from the listening socket.
  - `plutil -lint` can't validate JSON: it checks property lists only. Use `JSON.parse`, for example through
    `osascript -l JavaScript`.
  - In zsh, `log` is a shell builtin. Call `/usr/bin/log stream …` to read unified logs.
- notchi layout: `Models/`, `Services/` (hooks, socket, state machine, session store, per-provider services),
  `Views/`, `UI/`, `Core/`, `Resources/` (bundled hook scripts), and `Tests/`. It is large because of features beyond
  alerts: usage quotas, cost dashboards, Devin cloud and LLM-based "emotion analysis".
- claude-island layout: `App/`, `Core/`, `Events/`, `Models/`, `Services/{Hooks,Session,State,Tmux,Window,Update}`,
  `UI/`.
- **Minimum macOS:** notchi 15.0, claude-island 15.6.
- **Sandboxing: both are off** (`com.apple.security.app-sandbox = false`) and use the hardened runtime. The App Sandbox
  would block writing `~/.claude/settings.json`, inspecting other processes and creating sockets in arbitrary places.
  So these apps can't ship on the Mac App Store and are distributed directly (Developer ID).

### 3.8 Build, signing, notarization, updates, distribution

Background:
- **Codesigning** proves who built the app.
- **Notarization** is Apple's automated malware scan. The `notarytool` command uploads the app, and `stapler`
  attaches the approval ticket so it works offline.
- Without both, Gatekeeper blocks the app on other Macs. Both need a paid Apple Developer account ($99/yr) and a
  "Developer ID Application" certificate.

- **notchi:** a GitHub Actions workflow (`.github/workflows/release.yml`) runs on a version tag on `macos-15`:
  1. Import the signing certificate from secrets into a temporary keychain.
  2. `xcodebuild archive` and `-exportArchive`.
  3. Zip, `notarytool submit --wait`, then `stapler staple`.
  4. Build the DMG with `hdiutil`.
  5. Sign the DMG with Sparkle's `sign_update` (EdDSA key from secrets).
  6. Run `generate_appcast`, publish a GitHub Release, and commit the updated `appcast.xml`.

  A separate workflow runs tests.
- **claude-island:** the same steps run from local scripts (`scripts/build.sh`, `scripts/create-release.sh`), using a
  `notarytool` keychain profile and `create-dmg` if installed. The appcast is pushed to a separate website repo. It has a
  custom Sparkle "user driver" so update prompts appear inside the notch, and checks hourly.
- **Sparkle** is the standard open-source auto-update framework for apps distributed outside the App Store. The app
  reads an `appcast.xml` feed (`SUFeedURL` in Info.plist) and verifies downloads against an embedded public key
  (`SUPublicEDKey`). notchi sets `SURequireSignedFeed` and `SUVerifyUpdateBeforeExtraction`, both good hardening.
- **Distribution:** DMG on GitHub Releases for both. Neither repo contains a Homebrew cask. A cask is a small Ruby
  file in the user's or Homebrew's tap pointing at the DMG URL and SHA-256.

---

## 4. Agent integration research

### 4.1 Claude Code: current hook surface (verified against the docs, Dec 2026)

Source: [hooks reference](https://code.claude.com/docs/en/hooks).
- **34 events.** The ones Tether cares about:
  - `SessionStart` (`source`: startup/resume/clear/compact/fork)
  - `UserPromptSubmit`
  - `PreToolUse`, `PostToolUse`, `PostToolUseFailure`
  - `PermissionRequest`, `PermissionDenied`
  - `Notification`
  - `SubagentStart`, `SubagentStop`
  - `Stop`, `StopFailure`, **`Interrupt`**
  - `PreCompact`, `PostCompact`
  - `SessionEnd` (`reason`: clear/resume/logout/prompt_input_exit/other)
- **`Notification` types** include `permission_prompt`, `idle_prompt` (about 60 s after finishing with no input),
  `agent_needs_input`, `agent_completed` and `elicitation_dialog`.
- **Common input fields:** `session_id`, `transcript_path`, `cwd`, `permission_mode`, `hook_event_name`, plus
  `agent_id`/`agent_type` inside subagents.
- **Handler types:** `command`, `http`, `mcp_tool`, `prompt`, `agent`. HTTP hooks POST the same JSON. Failures and
  non-2xx responses **fail open** by default (`onFailure: "block"` is opt-in), and `allowedHttpHookUrls` can restrict them.
- **Hooks run in parallel.** The default timeout is 600 s for command and HTTP hooks, and `SessionEnd` gets only 1.5 s.
  Edits to settings files are picked up by Claude Code's file watcher without a restart.
- **Observed in M1** (2026-12-16, Claude Code 2.1.345):
  - A `command` hook running `nc -U <socket>` delivered `UserPromptSubmit` and then `Stop` to Tether, 1.4 s
    apart for a one-word `claude -p` reply. Headless runs fire these hooks too.
  - Hooks added to `settings.json` mid-session fired in the already-running interactive session, which
    confirms the file-watcher behavior above.

### 4.2 Google Antigravity

Antigravity has three products sharing one agent backend: the **App** (agent manager), the **IDE** (a VS Code
fork) and the **CLI** (`agy`). Findings are grouped by how sure we are.

#### Confirmed: official docs
Sources: [Hooks](https://antigravity.google/docs/hooks/), [ACP](https://antigravity.google/docs/ide/extensions/acp/),
[SDK lifecycle](https://antigravity.google/docs/sdk/lifecycle/).

- **Config files.** The global file `~/.gemini/config/hooks.json` is used by the App, the IDE and the CLI. A workspace
  file lives at `.agents/hooks.json`, and plugins can package their own. The CLI explicitly does *not* load hooks from
  `~/.gemini/antigravity-cli/settings.json`. The IDE has a Customizations → Hooks menu, and the CLI has `/hooks`.
- **Schema:**
  - The top level maps a *hook name* to an object holding `enabled` (default true) and event keys.
  - `PreToolUse` and `PostToolUse` take `[{ "matcher": "<regex on tool name>", "hooks": [handler…] }]`.
  - `SessionStart`, `PreInvocation`, `PostInvocation` and `Stop` take a **direct array of handlers**.
  - A handler is `{ "type": "command", "command": "…", "timeout": 30 }`. Only `command` is supported.
  - Commands run via `sh -c` with cwd set to the hooks.json directory.
  - **A malformed file is rejected entirely** (documented for CLI and ACP). A forum user reports that one wrong
    wrapper silently disabled all hooks.

  Example:
  ```json
  { "tether": {
      "SessionStart": [ { "type": "command", "command": "…/tether-hook antigravity", "timeout": 5 } ],
      "PreToolUse":   [ { "matcher": "*", "hooks": [ { "type": "command", "command": "…/tether-hook antigravity", "timeout": 5 } ] } ],
      "Stop":         [ { "type": "command", "command": "…/tether-hook antigravity", "timeout": 5 } ] } }
  ```
- **Events:** `SessionStart`, `PreToolUse`, `PostToolUse`, `PreInvocation` (before each model call),
  `PostInvocation`, `Stop` (when the execution loop ends).
- **Payload** (camelCase JSON on stdin):
  - Every event carries `conversationId`, `rootConversationId` (links subagents to the top conversation),
    `workspacePaths[]`, `cwd`, `transcriptPath` (`<app_data_dir>/brain/<conversationId>/.system_generated/logs/transcript.jsonl`),
    `artifactDirectoryPath`, `modelName`, `lastUserInput` and `hookEventName`.
  - Tool events add `toolCall {id, name, args}` and `stepIdx`. `PostToolUse` also adds `result` and `error`.
  - `Stop` adds `terminationReason` (`NO_TOOL_CALL`, `USER_CANCELED`, `ERROR`, `MAX_INVOCATIONS`, …), `error`,
    **`fullyIdle`** (true when the agent and all background tasks are done) and `continuationActive`.
- **Decisions hooks can return:**
  - `PreToolUse` can return `decision`: `allow` (defer to policy), `auto_approve`, `deny`, `ask`, `force_ask`
    or `deny_unless_prior_grant`, plus `reason`, an `overwrite` of args and `permissionOverrides`.
  - `Stop` can return `decision: "continue"`.
  - `PreInvocation` and `PostInvocation` can inject messages or terminate.
- **Tool names** include `run_command`, `read_file`, `write_file`, `edit_file`, `ask_question`, `invoke_subagent`,
  `call_mcp_tool` and `browser_*`.
- **What's missing:**
  - No event fires for *waiting for approval*, *needs input* or *notification*.
  - No `SessionEnd`.
  - No environment variables are documented for hook processes.
- **Version notes:** `rootConversationId` and `PostToolUse.result` need "App v2.38.0+ / CLI v1.5.22+".
- **ACP** (`agy acp`): a JSON-RPC server over stdio used by editor extensions such as JetBrains and Zed. It lets a
  client *drive* its own sessions (prompt, modes, permission prompts). It can't observe sessions the user runs
  in the App, IDE or terminal, so it doesn't help Tether's core job.
- **SDK:** a Python SDK with its own hooks (`on_interaction` for `ask_question`, `stop` and others), for programs
  built *on* Antigravity. It doesn't apply to the user's own sessions.

#### Observed on this machine (Antigravity App 2.9.1, IDE 2.10.0)
- `~/.gemini/config/` exists, and there's no `hooks.json` yet.
- Per-product data directories: `~/.gemini/antigravity/` (App), `~/.gemini/antigravity-ide/` (IDE). The
  CLI binary is at `~/.gemini/bin/agy` and **is not on `PATH`**.
- `brain/<uuid>/.system_generated/logs/transcript.jsonl` exists as documented. Its records have `type` values
  `USER_INPUT`, `PLANNER_RESPONSE`, `SYSTEM_MESSAGE`, `ERROR_MESSAGE`, `CHECKPOINT` and `GENERIC`, with
  `status`, `step_index`, `tool_calls` and token counts. I inspected key names only, not contents.
- **Version puzzle:** the app bundles report 2.9.x/2.10.x, but `daemon/hub_*.json` reports `lsVersion` 2.34–2.40.
  The docs' "v2.38.0+" most likely refers to this language-server version. That's unconfirmed, and the M4 spike settles it.
- `daemon/hub_*.json` files hold `{pid, httpPort, httpsPort, lsVersion, csrfToken}` for a local language-server API.
  Several files exist at once, so **stale files linger** after processes exit.
- `presence/*.lock` files are named by UUID. Their meaning is unknown.
- URL schemes registered: `antigravity://` and `antigravity-ide://`. Their routes are undocumented. The IDE ships an
  `antigravity-ide` CLI (like VS Code's `code`).
- Process names: the IDE runs as Electron with "Antigravity IDE Helper" processes.

#### Speculation and untested ideas (clearly unconfirmed)
- **Which product fired the hook.** The App, IDE and CLI share the global hooks.json. `transcriptPath`'s prefix
  (`antigravity` / `antigravity-ide` / `antigravity-cli`) should identify the product, and the process tree should confirm it.
- **Inferring "waiting for approval".** Candidates:
  1. A `PreToolUse` for a tool that normally prompts (e.g. `run_command`) with no `PostToolUse` after N seconds.
     It's cheap but guesses: slow commands look the same.
  2. Tether *becomes* the approver for chosen tools. Its `PreToolUse` hook blocks, shows Allow/Deny in the notch and
     returns `auto_approve`/`deny`, or `ask` on timeout so the native prompt takes over. This is accurate, but it changes
     Antigravity's permission behavior, and every matching tool call would ask, even ones policy would auto-allow.
     It would need a long `timeout` (the default is 30 s). Opt-in experiment only.
  3. Watching `transcript.jsonl` for a pending-step status. It's undocumented, and it's unknown whether pending
     approvals are written there at all.
  4. The local language-server API (port + CSRF token). This is undocumented and private, and could break on any update.
     A community tool is reported to read step status from a conversation DB and gets "waiting" wrong mid-turn
     ([agent-fleet #1424](https://github.com/k-k1/agent-fleet/issues/1424)). Avoid.
- **"Needs input":** `PreToolUse` with `toolCall.name == "ask_question"` should mean the agent is asking the user.
  It should be reliable, but it hasn't been tested.
- **Session end:** no hook. Use an idle timeout, and possibly process liveness of the host app.
- **Jump back:** activating the App or IDE by bundle ID will work. Opening the right *conversation* via
  `antigravity://…` is unknown. `antigravity-ide <workspace>` probably focuses the right window, but that's untested.
- **A VS Code extension inside the Antigravity IDE:** it could see editor windows and terminals, but no documented
  extension API exposes the Antigravity agent panel's state. Hooks make this unnecessary for now.
- Antigravity App has its own Settings → Notifications (sound) option, and the CLI has a `notifications` setting.
  Tether should coexist with these, not fight them.

---

## 5. What each project does well, and pitfalls spotted

### Done well, worth learning from
- **notchi:**
  - Defensive config editing: refuses unparseable files, atomic writes, follows symlinks, keeps permissions,
    and prunes only its own hook commands.
  - A guarded hook command that no-ops when the app is gone.
  - Socket security: a private directory with 0700, a 0600 socket and an ownership check in the script.
  - A provider-adapter abstraction with capability flags (e.g. `supportsPermissionPrompts`).
  - Never blocks headless runs.
  - Thoughtful sound suppression.
  - Tests for nearly everything, including dependency injection (closures for clock, process lookup and mouse
    location) so logic runs in tests without real windows or processes.
- **claude-island:**
  - A small, readable codebase.
  - An explicit, validated state-machine enum.
  - Version-gated hook registration.
  - Debounced screen-change handling.
  - A clear separation of notch geometry into a pure struct (`NotchGeometry`) that's easy to test.

### Pitfalls (to avoid in Tether)
1. **Overwriting an unparseable settings.json** (claude-island). This loses user data.
2. **Silent install on every launch** without consent (both auto-install, claude-island on every launch).
3. **Python dependency.** `python3` on a stock Mac is a stub that pops an "install developer tools" dialog. claude-island
   also falls back to `python` (Python 2 or missing).
4. **A socket in `/tmp`** (claude-island). This is a shared directory, so a same-path squatter could impersonate the app.
5. **Fragile request correlation.** Matching `PermissionRequest` to a cached `tool_use_id` is fragile. Use the open
   connection instead.
6. **Keystroke injection** (`tmux send-keys "1"`) to answer prompts is brittle and dangerous if the pane's state changed.
7. **Private APIs** (`bezelPath` via KVC) can break silently on OS updates.
8. **Multi-display coordinate bugs.** claude-island's event re-posting uses `NSScreen.main`.
9. **Timeouts that don't line up** (claude-island: settings says 86400 s, script gives up at 300 s). Set the agent-side
   timeout and the helper timeout together.
10. **Analytics** tied to the hardware UUID (claude-island) in a tool that sees your prompts and code. Tether: none.
11. **Feature sprawl** (notchi: costs, quotas, emotion analysis, cloud APIs, keychain prompts). Tether should stay
    focused on "an agent needs you".
12. **`kill(pid,0)` misread.** `EPERM` means the process exists (claude-island treats it as dead).
13. **Antigravity-specific:**
    - A malformed hooks.json disables *all* of the user's hooks, so Tether's installer must be extra careful.
    - Antigravity has no session-end hook.
    - Its daemon files go stale.
    - `agy` isn't on `PATH`.
14. **Claude Code version drift.** Registering unknown events can break older versions. Gate on `claude --version`.

---

## 6. Proposed architecture for Tether

```
 ┌──────────────┐  hook (stdin JSON)  ┌─────────────────────┐   Unix socket   ┌──────────────────────────────┐
 │ Claude Code  │ ──────────────────▶ │                     │ ──────────────▶ │ Tether.app                   │
 └──────────────┘                     │  tether-hook        │                 │  SocketListener              │
 ┌──────────────┐  hook (stdin JSON)  │  (signed Swift CLI  │ ◀────────────── │   └▶ Adapter (per agent)     │
 │ Antigravity  │ ──────────────────▶ │   inside the .app)  │  optional reply │       └▶ TetherEvent         │
 │ App/IDE/CLI  │                     └─────────────────────┘  (decision)     │           └▶ SessionStore     │
 └──────────────┘                                                             │               └▶ UI: menu bar │
                                                                              │                  + notch,     │
                                                                              │                  sounds, jump │
                                                                              └──────────────────────────────┘
```

**Components** (each one small and testable):

| Component | Responsibility |
|---|---|
| `tether-hook` | Tiny CLI, embedded in `Tether.app/Contents/MacOS/` or `Contents/Helpers/`. Reads stdin and adds host info: its parent process chain (PID, name, bundle ID if any), TTY, and environment hints (`TERM_PROGRAM`, `TERM_SESSION_ID`, `ITERM_SESSION_ID`, `TMUX`, `TMUX_PANE`, `CLAUDE_CONFIG_DIR`). Sends an **envelope** to the socket, half-closes, and waits for a reply **only until the app closes the connection** (the app closes immediately for non-blocking events). Caps its wait with `--max-wait`. Prints whatever reply it gets and always exits 0. No agent-specific logic. |
| `SocketListener` | Owns `~/Library/Application Support/Tether/tether.sock` (dir 0700, socket 0600). Verifies the peer UID, reads one envelope per connection, and keeps blocking connections in a `PendingRequests` table keyed by Tether's own request ID. **Decided in M1: BSD sockets with a `DispatchSource`** (`TetherCore/Sources/TetherCore/SocketListener.swift`). The peer-UID check needs the raw file descriptor for `getpeereid()`, and we found no public way to get one from Network.framework's `NWConnection`. |
| `AgentAdapter` (protocol) | One per agent. `normalize(envelope) → [TetherEvent]`, `render(decision, for: request) → stdout bytes`, `installer`, `capabilities` (can approve? has session-end?). Adding an agent = one adapter + one installer. |
| `SessionStore` (`@MainActor`, `@Observable`) | Applies events to per-session state (§7.3). Runs liveness and idle sweeps. Single source of truth for UI. |
| `Installer` (per agent) | Consent-based install/uninstall of hook entries with the safety rules in `CLAUDE.md` (refuse unparseable, backup, atomic, symlink-aware, idempotent, prune only ours). |
| `AttentionController` | Decides when to alert: notch animation, sound, optional system banner. Applies suppression (frontmost terminal, cooldown, headless). |
| `JumpService` | Focuses the session's host: process-tree walk → `NSRunningApplication.activate()`, then refinements (AppleScript tab by TTY for Terminal/iTerm2, `tmux select-pane`, editor CLI for VS Code-family, Antigravity by bundle ID). |
| UI | Phase A: `MenuBarExtra` (SwiftUI's menu bar item). Phase B: notch `NSPanel` + SwiftUI content, with the menu bar item kept as a fallback and for settings. |

Why the helper is dumb and the app does the thinking: hook commands live in other tools' config files and get
updated only when the user reinstalls. App logic updates with Sparkle. Keeping all interpretation in the app means a
Claude Code or Antigravity schema change is fixed by an app update alone.

---

## 7. Event protocol, version 1

There are two layers:
- The **envelope** is what `tether-hook` sends, with the raw agent payload untouched.
- The **TetherEvent** is the normalized form that adapters produce and the rest of the app consumes.

Third-party agents can also send TetherEvents directly (`"payload_format": "tether"`), which skips the adapter.
That's how new agents can be added without changing Tether.

### 7.1 Envelope (helper → app)

```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "$id": "https://github.com/jmcconne10/tether/schemas/envelope-v1.json",
  "title": "Tether hook envelope v1",
  "type": "object",
  "required": ["v", "agent", "received_at", "payload"],
  "additionalProperties": false,
  "properties": {
    "v": { "const": 1 },
    "agent": { "type": "string", "pattern": "^[a-z0-9-]+$", "examples": ["claude-code", "antigravity"] },
    "payload_format": { "enum": ["native", "tether"], "default": "native" },
    "received_at": { "type": "string", "format": "date-time" },
    "host": {
      "type": "object",
      "properties": {
        "hook_pid": { "type": "integer" },
        "process_chain": {
          "type": "array",
          "description": "Ancestors of the hook process, nearest first, capped at ~12.",
          "items": {
            "type": "object",
            "required": ["pid", "name"],
            "properties": {
              "pid": { "type": "integer" },
              "name": { "type": "string" },
              "bundle_id": { "type": "string" }
            }
          }
        },
        "tty": { "type": "string" },
        "env": {
          "type": "object",
          "description": "Allow-listed variables only, never the full environment.",
          "additionalProperties": { "type": "string" }
        }
      }
    },
    "payload": { "type": "object", "description": "The agent's stdin JSON, unmodified (or a TetherEvent if payload_format is tether)." }
  }
}
```

### 7.2 TetherEvent (normalized)

```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "$id": "https://github.com/jmcconne10/tether/schemas/event-v1.json",
  "title": "TetherEvent v1",
  "type": "object",
  "required": ["v", "id", "time", "agent", "session", "kind"],
  "properties": {
    "v": { "const": 1 },
    "id": { "type": "string", "format": "uuid" },
    "time": { "type": "string", "format": "date-time" },
    "agent": { "type": "string", "pattern": "^[a-z0-9-]+$" },
    "product": { "type": "string", "description": "Optional sub-product, e.g. antigravity-app | antigravity-ide | antigravity-cli." },
    "session": {
      "type": "object",
      "required": ["id"],
      "properties": {
        "id": { "type": "string", "description": "Agent-native session id (Claude session_id, Antigravity conversationId)." },
        "parent_id": { "type": "string", "description": "Root/parent session for subagents (Antigravity rootConversationId)." },
        "subagent_id": { "type": "string", "description": "Claude agent_id when the event comes from inside a subagent." },
        "cwd": { "type": "string" },
        "workspace_paths": { "type": "array", "items": { "type": "string" } },
        "transcript_path": { "type": "string" },
        "title": { "type": "string" },
        "interactive": { "type": "boolean", "default": true }
      }
    },
    "kind": {
      "enum": [
        "session.started", "turn.started", "tool.started", "tool.finished",
        "attention.permission", "attention.input",
        "turn.finished", "turn.interrupted", "turn.failed", "session.ended"
      ]
    },
    "tool": {
      "type": "object",
      "properties": {
        "name": { "type": "string" },
        "id": { "type": "string" },
        "summary": { "type": "string", "maxLength": 200, "description": "Short human-readable input, e.g. the command or file name." },
        "error": { "type": "string" }
      }
    },
    "attention": {
      "type": "object",
      "properties": {
        "reason": { "enum": ["permission", "question", "idle", "elicitation", "other"] },
        "message": { "type": "string" },
        "confidence": { "enum": ["reported", "inferred"], "description": "inferred = heuristic (e.g. Antigravity approval wait); UI must show it as such." }
      }
    },
    "outcome": {
      "type": "object",
      "properties": {
        "reason": { "type": "string", "description": "Agent's own reason, e.g. USER_CANCELED, prompt_input_exit." },
        "error": { "type": "string" },
        "background_work": { "type": "boolean", "description": "true if the agent stopped but background tasks still run (Antigravity fullyIdle=false)." }
      }
    },
    "request": {
      "type": "object",
      "description": "Present when the hook is waiting for a decision.",
      "required": ["id", "options"],
      "properties": {
        "id": { "type": "string" },
        "options": { "type": "array", "items": { "enum": ["allow", "allow_always", "deny"] } },
        "expires_at": { "type": "string", "format": "date-time" }
      }
    },
    "host": { "$ref": "envelope-v1.json#/properties/host" },
    "raw": { "type": "object", "description": "Original payload, kept for debugging; never logged above debug level." }
  }
}
```

### 7.3 Decision (app → helper), and session state

Inside the app, a decision is `{ "v": 1, "request_id": "…", "decision": "allow" | "allow_always" | "deny" | "defer", "message": "…" }`.
The adapter renders it into the agent's own output format before the app writes it to the socket. `defer`
(or a timeout) means "write nothing", so the agent shows its native prompt.

Session states and transitions (derived in `SessionStore`):

| Event kind | → State | Alert? |
|---|---|---|
| `session.started` | `idle` | no |
| `turn.started`, `tool.started`, `tool.finished` | `working` | no (clears earlier alerts) |
| `attention.permission` | `needsPermission` | **yes** |
| `attention.input` | `needsInput` | **yes** |
| `turn.finished` | `finished` (until seen or dismissed, then `idle`) | **yes**, unless `background_work` |
| `turn.interrupted` | `idle` | no (the user did it) |
| `turn.failed` | `finished` with error | **yes** |
| `session.ended`, dead process, idle timeout | removed | no |

### 7.4 Adapter mappings

**Claude Code → TetherEvent**

| Claude hook | TetherEvent |
|---|---|
| `SessionStart` | `session.started` |
| `UserPromptSubmit` | `turn.started` |
| `PreToolUse` / `PostToolUse` / `PostToolUseFailure` | `tool.started` / `tool.finished` (with `tool.error`) |
| `PermissionRequest` (interactive) | `attention.permission` + `request` (blocking; reply rendered as `hookSpecificOutput.decision`) |
| `Notification` `permission_prompt` | ignored when a `PermissionRequest` is pending, else `attention.permission` |
| `Notification` `idle_prompt` / `agent_needs_input` / `elicitation_dialog` | `attention.input` |
| `Stop` | `turn.finished` (`background_work` from `background_tasks`) |
| `StopFailure` | `turn.failed` |
| `Interrupt` | `turn.interrupted` |
| `SubagentStart` / `SubagentStop` | `tool.started` / `tool.finished` on the parent (no alert) |
| `SessionEnd` | `session.ended` |

**Antigravity → TetherEvent** *(to be validated in the M4 spike)*

| Antigravity hook | TetherEvent |
|---|---|
| `SessionStart` | `session.started` |
| `PreInvocation` (first after a new `lastUserInput`) | `turn.started` |
| `PreToolUse` with `toolCall.name == "ask_question"` | `attention.input` (`confidence: reported`) |
| `PreToolUse` (other) | `tool.started`; an approval-wait heuristic may later emit `attention.permission` (`confidence: inferred`) |
| `PostToolUse` | `tool.finished` (clears any inferred approval wait) |
| `Stop` with `fullyIdle: true`, reason `NO_TOOL_CALL` etc. | `turn.finished` |
| `Stop` with `fullyIdle: false` | `turn.finished` with `background_work: true` (no alert yet) |
| `Stop` with `terminationReason: USER_CANCELED` | `turn.interrupted` |
| `Stop` with `terminationReason: ERROR` | `turn.failed` |
| *(no hook)* | `session.ended` via idle timeout |

`session.parent_id = rootConversationId` when it differs from `conversationId`. Subagent conversations roll up
into their root in the UI.

---

## 8. MVP plan: small milestones

Each milestone is reviewed before the next begins. Every one ends with something runnable.

| # | Milestone | Done when | You'll learn |
|---|---|---|---|
| **M1** | **Menu bar heartbeat.** A SwiftUI `MenuBarExtra` app (no Dock icon) listening on the Unix socket. Hooks are added *by hand* to `~/.claude/settings.json` for `UserPromptSubmit` and `Stop` using macOS's built-in `nc -U "<socket>"`, which pipes the hook's stdin JSON straight to the socket. The icon shows idle / working / done. No installer, helper, notch or persistence. | Type a prompt in Claude Code and the icon changes to *working*. When Claude finishes it changes to *done*. Quitting Tether doesn't disturb Claude. | Xcode project setup, the SwiftUI app lifecycle, `LSUIElement`, `@Observable`, `@MainActor`, a Unix socket listener, `Codable` JSON |
| M2 | **Protocol + Claude adapter + many sessions.** `TetherEvent`, the Claude adapter, `SessionStore` with the §7.3 state table, a session list in the menu (project name, state, age), and liveness and idle cleanup. Unit tests from recorded payload fixtures. | Two Claude sessions in different folders show separately and correctly. Closing one removes it. Tests pass. | Swift enums with associated values, protocols, Swift Testing (`@Test`, `#expect`), dependency injection |
| M3 | **`tether-hook` helper + Claude installer.** Build the helper as a second target embedded in the app. Auto-install on first launch, then a notice with Undo (decision 2). Backup, safe install and uninstall, version gating, and "don't reinstall after undo". | Fresh install → hooks installed → notice shows the change → works. Undo restores settings.json exactly, and a relaunch doesn't reinstall. Malformed-file and symlink tests pass. | Multi-target Xcode projects, embedding binaries, file system APIs, atomic writes |
| M4 | **Antigravity spike (research code, thrown away).** A logging-only `tether-hook antigravity --record` in `~/.gemini/config/hooks.json`. Collect real payloads from the App, IDE and CLI, and confirm `fullyIdle`, `USER_CANCELED`, `ask_question`, `rootConversationId`, the version gates and product detection. Measure the PreToolUse→PostToolUse gap on commands that prompt versus ones that auto-run. | Fixtures saved, §4.2 and §7.4 updated with facts, and a decision made on the approval-wait approach. | How Antigravity behaves in practice |
| M5 | **Antigravity adapter + installer.** Manages a `"tether"` entry in hooks.json, with even stricter validation (a malformed file disables all hooks). Includes the inferred approval-wait alert, on by default and labeled as a guess (decision 3). | Antigravity App, IDE and CLI sessions appear alongside Claude sessions, with *finished*, *needs input* and *probably waiting for approval* alerts. | Reusing the adapter pattern, timers |
| M6 | **Notch UI.** `NSPanel` overlay with a collapsed indicator (count and color of sessions needing you), expanded list on hover or click, click-through elsewhere, no-notch pill, display picker, rebuild on screen changes. The menu bar item stays. | Works on the built-in display, on an external display and with the lid closed. | AppKit windows, levels, hit-testing, tracking areas, SwiftUI animation |
| M7 | **Alerts.** Sounds with suppression rules, optional system notifications (`UNUserNotificationCenter`), per-agent toggles. | One chime per attention event, none when you're already looking at that terminal. | User Notifications framework, `NSWorkspace` frontmost-app checks |
| M8 | **Jump back.** Activate the host app for both agents. Tab-level for Terminal and iTerm2 (AppleScript by TTY) and tmux. Folder-level for VS Code-family editors and the Antigravity IDE. | Clicking a session brings you to the right tab or window. | Process inspection (`proc_pidinfo`), Apple Events and the Automation permission |
| M9 | **Approve or deny Claude permissions from the notch.** A blocking `PermissionRequest` flow with Allow once / Always / Deny and a timeout falling back to the terminal prompt. | Approving in the notch runs the tool, and ignoring it leaves the normal prompt working. | Long-lived socket connections, timeouts, concurrency |
| M10 | **Ship it.** Developer ID signing, hardened runtime, notarization in GitHub Actions, DMG, Sparkle updates with a signed feed, Homebrew cask. | A friend can install from the DMG or `brew install --cask`, and it auto-updates. | Codesigning, notarization, CI secrets, Sparkle |
| Later | Antigravity approve-from-notch experiment (§4.2 option 2), more agents (Codex, Gemini CLI, Cursor), a public `docs/protocol.md` for third-party senders. | | |

**M1 in detail** (the first thing we'll build after your review):
1. Create an Xcode macOS App project named Tether (SwiftUI, Swift, macOS 26 deployment target, bundle ID
   `io.github.jmcconne10.tether`, sandbox off), and set `LSUIElement = YES`.
2. `TetherApp` with a `MenuBarExtra` whose SF Symbol icon depends on one `@Observable` `AppState.status`.
3. `SocketListener`: create the directory (0700), bind the socket (0600), accept connections, read until EOF,
   decode `{ "hook_event_name": … }`, and update the status on the main actor.
4. Add the hook by hand, documented in the README, not automated:
   `{"type":"command","command":"nc -U \"$HOME/Library/Application Support/Tether/tether.sock\" 2>/dev/null; exit 0"}`
   for `UserPromptSubmit` and `Stop`.
5. Verify the fail-open behavior: quit Tether, use Claude, and confirm no errors or delays.

---

## 9. Decisions from review (2026-12-13)

| # | Question | Decision | Consequences |
|---|---|---|---|
| 1 | Minimum macOS | **macOS 26** | Newest SwiftUI/AppKit APIs and the Liquid Glass look with no availability checks. The audience is limited to Macs already on macOS 26. |
| 2 | Hook install behavior | **Auto-install with notice** | Install on first launch for detected agents, then show what changed and offer **Undo**. If the user undoes or uninstalls, never auto-reinstall. All file-safety rules still apply (refuse unparseable files, backup, atomic, prune only ours). |
| 3 | Antigravity approval waits | **Inferred signal on by default** ([ADR 0003](adr/0003-infer-antigravity-approval-waits.md)) | Ships in M5 using the heuristic measured in M4 (`PreToolUse` without `PostToolUse` after a threshold). Marked `confidence: "inferred"`, labeled as a guess in the UI, and can be turned off in settings. |
| 4 | Apple Developer account | **Already enrolled** | M10 uses full Developer ID signing, notarization, Sparkle and a Homebrew cask. Signing can be set up early so local builds behave like release builds (e.g. notification permission). |
| 5 | Bundle ID | **`io.github.jmcconne10.tether`** ([ADR 0004](adr/0004-bundle-id-and-support-folder.md)) | Helper: `io.github.jmcconne10.tether.hook`. Support folder: `~/Library/Application Support/Tether/`. Permanent after the first release. |

---

## Sources

- Claude Code hooks reference: https://code.claude.com/docs/en/hooks
- Claude Code hooks guide: https://code.claude.com/docs/en/hooks-guide
- Antigravity hooks: https://antigravity.google/docs/hooks/
- Antigravity ACP (IDE extensions): https://antigravity.google/docs/ide/extensions/acp/
- Antigravity SDK lifecycle hooks: https://antigravity.google/docs/sdk/lifecycle/
- Antigravity SDK announcement: https://antigravity.google/blog/introducing-google-antigravity-sdk/
- Forum, "Hooks in Antigravity": https://discuss.ai.google.dev/t/hooks-in-antigravity/120458
- Forum, Lumo notch companion: https://discuss.ai.google.dev/t/show-tell-lumo-native-macos-notch-companion-for-antigravity-cli-gemini/186720
- Vibe Island, Antigravity page: https://vibeisland.app/antigravity/
- agent-fleet issue #1424 (Antigravity "waiting" misdetection): https://github.com/k-k1/agent-fleet/issues/1424
- Antigravity notification guide (third-party): https://orbtile.com/guides/antigravity-agent-waiting-notification
- notchi source: https://github.com/sk-ruban/notchi (GPL-3.0)
- claude-island source: https://github.com/farouqaldori/claude-island (Apache-2.0)
