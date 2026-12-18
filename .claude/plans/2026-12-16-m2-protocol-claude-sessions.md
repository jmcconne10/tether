# M2: Protocol + Claude adapter + many sessions (plan)

- **Date:** 2026-12-16
- **Branch:** `m2-protocol-claude-sessions` (off `main`)
- **Source:** `docs/research.md` §7, §8 (M2 row), §9; CLAUDE.md decisions 1–4; M1 Handoff
- **Status:** Proposed, waiting for review

## Goal

Replace M1's single `idle/working/done` status with real per-session tracking. Raw Claude Code hook
payloads are normalized into `TetherEvent`s by a `ClaudeCodeAdapter`. A `SessionStore` derives each
session's state from the §7.3 table. The menu lists every session (project name, state, age), and the
menu bar icon shows the most urgent one. Dead and idle sessions are cleaned up.

**Done when** (from §8): two Claude sessions in different folders show separately and correctly. Closing
one removes it. Tests pass.

**Out of scope:** the `tether-hook` helper and installer (M3), blocking permission replies and decision
rendering (M9), Antigravity (M4/M5), notch (M6), sounds and notifications (M7), jump back (M8),
`payload_format: "tether"` from third parties (Later), tool summaries in the UI.

## The one real problem: liveness without the helper

"Closing one removes it" needs more than `SessionEnd`. That hook fires on `/exit` and Ctrl-D, but probably
not when you close the terminal window or kill the process. The backstop is `kill(pid, 0)` on the agent's
PID, and Claude's hook JSON has no PID. The helper that would collect it (`host.process_chain`) arrives in M3.

**Proposal: a dev-only stand-in for the helper, `scripts/dev-hook.sh`.** The hand-added hooks call it
instead of bare `nc`. It:
1. reads stdin,
2. wraps it in a real §7.1 envelope (`v`, `agent`, `received_at`, `host.hook_pid`, and a short
   `host.process_chain` built with `ps`: pid and command name for 4 ancestors),
3. pipes it to `nc -U <socket>`, with `2>/dev/null; exit 0` so it fails open as M1 does,
4. if `TETHER_RECORD_DIR` is set, also appends the raw stdin to a file there, which is how we capture fixtures.

The app picks the agent's PID from the chain: the first ancestor that isn't a shell (`sh`, `bash`, `zsh`,
`dash`). That's a pure function in TetherCore, and M3's helper fills in the same chain, so this logic survives.

Why a script: it proves the envelope path end to end now instead of in M3. It also gives the M3 installer one
path to find and remove (the M1 handoff worried about hand-added `nc` entries). The "no bash" rule in CLAUDE.md is
about what ships to users. This script never ships and is deleted in M3.

*Alternatives considered:* `LOCAL_PEERPID` on the socket plus a parent walk in the app (racy: `nc` often
exits before we accept). Or defer PID liveness to M3 and rely on `SessionEnd` plus idle timeout (doesn't
meet "closing one removes it" when a window is closed).

The decoder still accepts a **bare** Claude payload (no envelope), treated as `claude-code` with no PID, so the
documented `echo … | nc -U` test command keeps working. Those sessions fall back to the idle timeout.

## Key decisions in this plan

1. **`docs/protocol.md` becomes the source of truth** (CLAUDE.md decision 3 says this happens in M2). Move
   §7 there with the refinements below and leave a pointer in `research.md`.
2. **Model types** (Swift concepts I'll explain as they come up):
   - `JSONValue`: a recursive `enum` with associated values (`.string`, `.number`, `.object([String: JSONValue])`, …).
     It holds `raw` and the envelope's payload without fixing their shape.
   - `Envelope`: a `Decodable` struct matching §7.1.
   - `TetherEvent`: a `Codable` struct matching §7.2. `kind` is a `String`-backed enum. `tool`,
     `attention`, `outcome` and `request` are optional nested structs, so it round-trips to the schema's JSON.
   - `SessionState`: an enum with associated values, e.g. `.finished(error: String?)`.
3. **An `AgentAdapter` protocol** with one method: `normalize(payload:host:receivedAt:) -> TetherEvent?`.
   It returns `nil` for hooks we ignore. `ClaudeCodeAdapter` implements it. An `AdapterRegistry` maps `agent` →
   adapter, so adding Antigravity in M5 means adding an adapter and nothing else. Decision rendering
   (§7.3, app → agent) is left off the protocol until M9 needs it.
4. **Mapping follows §7.4**, with `interactive` left at its default for now (detecting `claude -p` needs the
   process chain's arguments, which comes in M3).
5. **Two refinements to the §7.3 state table:**
   - `attention.input` with reason `idle` (Claude's `idle_prompt`, about 60 s after a turn ends) **doesn't change
     a session that's `finished` or `idle`.** Otherwise a turn you've already marked as seen would come back as
     "needs input" a minute later, which means the same thing as "finished".
   - `Notification` `permission_prompt` and `PermissionRequest` both map to `needsPermission`. The table's
     "ignored when a PermissionRequest is pending" then needs no extra state: the result is the same.
6. **The state machine is a pure function**, `Session.applying(_ event:) -> Session`, so the §7.3 table is
   one parameterized test. `SessionStore` (`@MainActor @Observable`) holds `[SessionKey: Session]` and adds
   what needs the outside world, all injected: a clock, `ProcessLiveness` (`kill(pid, 0)`, where `EPERM` means
   alive) and the timeouts.
7. **Cleanup rules**, run by `store.sweep(now:)`. The app calls it every 15 s from a timer. Tests call it directly.
   - `session.ended` → remove at once.
   - PID known and dead → remove.
   - PID known and alive → keep, however long it's quiet (it's a real open session).
   - No PID → remove after **1 hour** with no events (the value is a parameter).
8. **Seen/dismiss:** clicking a session row in the menu marks it seen (`finished` → `idle`). "Mark All as Seen"
   does it for every session. Jump back is M8.
9. **Menu bar icon = most urgent state** across sessions: needsPermission > needsInput > finished > working > idle.
   Each gets its own SF Symbol. The menu shows one row per session: project folder name (last path component of `cwd`),
   state, and time since the last state change.
10. **Listener change:** `SocketListener` hands over raw `Data` instead of decoding `HookMessage` itself.
    Decoding moves into a `HookPipeline` (Data → envelope → adapter → event), which can be tested without a
    socket. I'll also add the double-`start()` guard from the M1 handoff. `AppState` and `HookMessage` are deleted.
11. **Fixtures are real but scrubbed.** Captured payloads contain prompts, paths and session IDs. Before
    committing, I replace prompt text, `$HOME` paths and IDs with placeholders and show you the diff. They go in
    `TetherCore/Tests/TetherCoreTests/Fixtures/claude-code/<Event>[-variant].json`.

## Files

```
scripts/dev-hook.sh                         dev-only envelope builder + optional recorder (deleted in M3)
docs/protocol.md                            §7 moved here, with refinements; research.md §7 → pointer
TetherCore/Sources/TetherCore/
  Protocol/JSONValue.swift
  Protocol/Envelope.swift                   + bare-payload fallback, agentPID(from: process_chain)
  Protocol/TetherEvent.swift
  Adapters/AgentAdapter.swift               protocol + AdapterRegistry
  Adapters/ClaudeCodeAdapter.swift
  Sessions/Session.swift                    SessionKey, SessionState, pure applying(_:)
  Sessions/SessionStore.swift               @MainActor @Observable; apply, markSeen, sweep, mostUrgent
  Sessions/ProcessLiveness.swift            protocol + kill(pid, 0) implementation
  HookPipeline.swift                        Data → TetherEvent?
  SocketListener.swift                      (changed) onData, double-start guard
  AppState.swift, HookMessage.swift         (deleted)
TetherCore/Tests/TetherCoreTests/
  Fixtures/claude-code/*.json
  JSONValueTests, EnvelopeTests, TetherEventTests, ClaudeCodeAdapterTests,
  SessionTests, SessionStoreTests, HookPipelineTests, SocketListenerTests (updated)
Tether/Tether/
  TetherApp.swift                           session list menu, aggregate icon
  AppDelegate.swift                         pipeline wiring, sweep timer
README.md                                   hook setup now uses dev-hook.sh and more events
```

## Steps

Each code step is a red→green TDD cycle (the `tdd` skill) followed by a small commit.

0. **Spike: PID chain and fixtures.** Write `dev-hook.sh` and a `settings.json` snippet with the hook events we
   map (SessionStart, UserPromptSubmit, Pre/PostToolUse, PostToolUseFailure, PermissionRequest, Notification,
   Subagent*, Stop, StopFailure, Interrupt, SessionEnd). **You** add the snippet to `~/.claude/settings.json`, or I
   do it with your OK. It replaces the two M1 `nc` entries. Run sessions with `TETHER_RECORD_DIR` set to the
   scratchpad, confirm the process chain reaches the `claude` process, and scrub the recorded payloads into fixtures.
1. **`docs/protocol.md`:** move §7 and apply decisions 4 and 5.
2. **`JSONValue` + `Envelope`:** decoding, the bare fallback, `agentPID` from the chain.
3. **`TetherEvent`:** Codable round trip against the schema's field names.
4. **`ClaudeCodeAdapter`:** one test per §7.4 row, driven by fixtures.
5. **`Session` state machine:** the §7.3 table plus the refinements.
6. **`SessionStore`:** keys, markSeen, mostUrgent, sweep (ended / dead / alive / idle timeout).
7. **`HookPipeline` + listener change.**
8. **App UI:** session list, icon, sweep timer, wiring. Delete `AppState`/`HookMessage`. Build.
9. **Manual verification of "done when":** two Claude sessions in two folders, then close one with `/exit` and
   close the other's terminal window. Both should disappear (the second within one sweep, about 15 s).

## Open questions for you

1. ~~Is the `dev-hook.sh` stand-in OK?~~ **Decided 2026-12-16: yes, use `dev-hook.sh` in M2.**
2. ~~Is the 1-hour idle timeout OK for sessions without a PID?~~ **Decided 2026-12-16: yes, 1 hour.**
3. ~~Who edits `~/.claude/settings.json` in step 0?~~ **Decided 2026-12-16: Claude does, backing it up
   first and showing the diff.**

## Progress (2026-12-17)

Steps 0–8 done and committed. 56 tests pass; the app builds. Changes from the plan, found along the way:
- Subagent hooks are ignored instead of mapped to tool events: an internal `SubagentStop` follows every `Stop`.
- `turn.finished` with background work keeps the session `working` (no alert).
- The listener ignores empty connections (another Tether probing the socket); a second `start()` is a no-op.
  The M1 handoff's "leak" didn't happen: the second start threw `alreadyRunning` instead.
- The listener-failure message moved from `AppState` to `SessionStore`.

## Manual verification (step 9)

Quit the M1 build first, then run the new one (⌘R in Xcode, or open it from DerivedData).

| # | Do | Expect | Result |
|---|---|---|---|
| 1 | `mkdir -p /tmp/tether-a /tmp/tether-b`; in two terminal windows run `claude` in `tether-a` and `claude --permission-mode default` in `tether-b` | Two rows, `tether-a` and `tether-b`, both Idle | Pass |
| 2 | In `tether-a`, ask for something short | Its row goes Working…, then Finished; icon becomes a checkmark | Pass |
| 3 | Click the `tether-a` row | It goes back to Idle | Pass |
| 4 | In `tether-b`, ask it to `run touch x.txt` and don't answer the prompt | `tether-b` shows Needs permission; icon is a raised hand | Pass |
| 5 | In `tether-a`, type `/exit` | `tether-a` disappears at once | Pass |
| 6 | Close `tether-b`'s terminal window without exiting Claude | `tether-b` disappears within about 15 s | Pass |
| 7 | In a session, ask Claude to use `AskUserQuestion`; leave it unanswered 10 s or more | Needs input, and it stays that way | Pass (after the fix in `048cf1c`; first run showed Needs permission) |

Verified by the owner on 2026-12-17 with the rebuilt app. Note: the icon shows the most urgent session, so an
unseen Finished row (e.g. a VS Code Claude session) keeps the icon a checkmark while another session works.

## Handoff (2026-12-17)

**State:** Tether's menu bar app tracks every Claude Code session separately (project folder, state, age), with
the icon showing the most urgent one. Hooks reach it through the dev-only `scripts/dev-hook.sh`, which wraps
payloads in the v1 envelope with the Claude PID. Sessions are removed on `/exit`, when the Claude process dies
(15 s sweep), or after 1 h idle without a known PID. 59 Swift Testing tests pass and the app builds.

**"Done when" check:**

| Criterion | Status | Evidence |
|---|---|---|
| Two Claude sessions in different folders show separately and correctly | Met | Owner's manual checks 1–4 and 7 (table above) |
| Closing one removes it | Met | Owner's checks 5 (`/exit`) and 6 (window closed) |
| Tests pass | Met | `swift test --package-path TetherCore`: 59 tests passed, 2026-12-17 |

**Open issues:**
- `~/.claude/settings.json` holds 13 hand-added hook entries that run `scripts/dev-hook.sh`. **The M3 installer
  must remove them** (identify them by the `dev-hook.sh` path), and M3 deletes the script. Backups:
  `~/Library/Application Support/Tether/backups/claude-settings.json.2026-12-16-before-m2` (M1 state) and
  `~/.claude/settings.json.bak` (pre-M1 original).
- Raw recordings with real prompts sit in `~/Library/Application Support/Tether/recordings/`. Delete when no
  longer useful.
- Headless `claude -p` runs appear as sessions and raise *finished* alerts. Detecting them needs the process
  chain's arguments → M3 helper.
- UX: the icon shows the most urgent state, so an unseen *finished* (e.g. a VS Code Claude session) hides
  *working* elsewhere. Revisit with the notch UI (M6) and alerts (M7).
- Sessions are kept in memory only; after an app restart a session reappears on its next hook event.
- One recording showed two `SessionStart`s with different IDs from what was probably a double launch; the
  first never sent more. PID liveness removes such leftovers if their process dies. Not seen again.
- Carried from M1: the cross-user peer check can't be unit tested.

**Deferred:**
- `request` on events and rendering decisions back to Claude (`hookSpecificOutput.decision`), including
  answering `AskUserQuestion` → **M9**.
- `payload_format: "tether"` from third-party senders → Later (public protocol).
- Tool summaries in the UI → M6.
- Concurrent socket connections → M9 (unchanged from M1).

**Tried and abandoned:**
- Mapping `SubagentStart`/`SubagentStop` to tool events (the original §7.4 row): the internal `SubagentStop`
  after every `Stop` wiped the *finished* alert. They're ignored now.

**Starter prompt for M3:**

```
Start milestone M3 from docs/research.md §8 ("tether-hook helper + Claude installer"). Read CLAUDE.md,
docs/research.md §8 and §9, docs/protocol.md, docs/adr/, and the Handoff section of
.claude/plans/2026-12-16-m2-protocol-claude-sessions.md first (note: the installer must also remove the
hand-added dev-hook.sh entries, and the helper must send the same envelope dev-hook.sh sends today). Plan before
writing any code: give me the plan, save it to .claude/plans/, and wait for my approval. Use the tdd skill and keep
testable logic in the TetherCore package. Work on a new branch off main (merge m2-protocol-claude-sessions first
if it isn't merged yet).
```
