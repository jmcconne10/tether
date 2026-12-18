# M3: `tether-hook` helper + Claude installer (plan)

- **Date:** 2026-12-17
- **Branch:** `m3-helper-claude-installer` (off `main`, after merging M2)
- **Source:** `docs/research.md` §8 (M3 row), §9 (decision 2); CLAUDE.md decisions 1, 2, 6; `docs/protocol.md` §1;
  M2 Handoff
- **Status:** Approved 2026-12-17

## Goal

Replace the dev-only `scripts/dev-hook.sh` with a real, signed Swift helper, `tether-hook`, embedded in
`Tether.app`. Add a Claude Code installer that puts Tether's hooks into `~/.claude/settings.json` on first
launch, shows a notice listing exactly what changed with **Undo**, and never reinstalls after Undo or uninstall.

**Done when** (from §8): fresh install → hooks installed → the notice shows the change → it works. Undo restores
settings.json exactly, and a relaunch doesn't reinstall. Malformed-file and symlink tests pass.

**Out of scope:** blocking replies and `PermissionRequest` decisions (M9), Antigravity hooks and
`--record` (M4/M5), a full Settings window (only a menu section now), notch (M6), Sparkle and release signing (M10).

## Key decisions in this plan

1. **Helper = an Xcode Command Line Tool target `tether-hook`** (bundle ID `io.github.jmcconne10.tether.hook`),
   embedded with a Copy Files phase at `Tether.app/Contents/Helpers/tether-hook` (Apple's recommended place for
   helper tools; signed along with the app). Its `main.swift` is a few lines. All its logic is in TetherCore
   (`HookHelper`), so it's unit tested, and it encodes the same `Envelope` type the app decodes, so the two can't
   drift. I edit `project.pbxproj` myself and prove it with `xcodebuild`; if that turns out fragile, I'll give you
   click-by-click Xcode steps instead.
2. **What the helper does** (a dumb pipe, CLAUDE.md decision 1), in this order, and always exits 0 with no output:
   1. Read stdin (capped at 4 MiB; over the cap → exit 0). Empty or not a JSON object → exit 0.
   2. If the socket doesn't exist → exit 0 before any other work.
   3. Build the v1 envelope: `agent` from `argv[1]`, `received_at`, `host.hook_pid`, `host.process_chain`
      (up to 12 ancestors via `sysctl`/`proc_pidpath`, nearest first), and `host.tty` of the agent if it has one
      (cheap now, needed by M8).
   4. Connect and send with a **1 s** send timeout, then close. No reply is read in M3 (blocking waits are M9).
3. **Headless `claude -p` detection** (M2 open issue). The app needs the agent's arguments, but `claude -p "…"`
   puts the prompt in argv, so the helper must not send argv. It sends **only arguments that start with `-`**
   (`process_chain[].flags`, e.g. `["-p", "--permission-mode"]`) for each non-shell ancestor. The app keeps the
   logic: `ClaudeCodeAdapter` sets `session.interactive = false` when the agent's flags include `-p` or `--print`,
   and `SessionStore` ignores non-interactive sessions (no row, no alert). Adds one optional field to the envelope
   schema in `docs/protocol.md` §1.
4. **Hook command**, same shape as CLAUDE.md decision 2, with an absolute path (quoted and escaped for `sh`):
   `f="/Applications/Tether.app/Contents/Helpers/tether-hook"; [ -x "$f" ] || exit 0; exec "$f" claude-code`,
   `"timeout": 5`. One matcher-less group per event, added as Tether's own group, never merged into a user's group.
5. **Events installed:** `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`,
   `PermissionRequest`, `Notification`, `Stop`, `StopFailure`, `Interrupt`, `SessionEnd`. The subagent events are
   dropped (the adapter ignores them since M2).
6. **Version gating.** Each event gets a minimum Claude Code version, taken from the Claude Code changelog
   (step 1 researches them and records them in `docs/research.md` §4.1). Finding `claude` from a GUI app: its
   `PATH` is minimal, so look in known install locations first (`~/.local/bin`, `~/.claude/local`,
   `/opt/homebrew/bin`, `/usr/local/bin`), then fall back to `$SHELL -lc 'command -v claude'` with a 3 s timeout,
   off the main thread. **Version unknown → install only the long-standing baseline events** (the ones every
   supported version has). Version gating also decides when to **add** events after a Claude upgrade (on launch, if
   installed and the version now allows more).
7. **Exact restore needs an order-preserving JSON model.** Foundation's `JSONSerialization` loses key order and
   reformats, so "Undo restores settings.json exactly" would fail. I'll write a small JSON document type in
   TetherCore that keeps key order and number spelling, plus a printer that matches `JSON.stringify(v, null, 2)`,
   which is how Claude Code writes the file. A file Claude Code wrote round-trips byte for byte, and removing our
   entries gives back the original bytes. On top of that, **Undo restores the backup bytes directly when the file
   is unchanged since our install** (hash recorded at install), and only falls back to surgical removal when
   something else edited it since.
8. **Identifying our entries:** a `command` hook whose command runs a file named `tether-hook` inside a
   `*.app/Contents/Helpers/` folder. Removal deletes only those hook objects; a group left empty is dropped, an
   event array left empty is dropped, and `hooks` left empty is dropped. Re-running install is idempotent.
   **Path repair:** if the app moved (e.g. DerivedData → `/Applications`), launch rewrites our entries to the new
   path. That counts as repairing an existing install, not reinstalling: it runs only while the record says
   `installed`, so it never brings hooks back after Undo. (Two copies of Tether, e.g. a dev build and a release, would
   keep rewriting the path to whichever launched last.)
9. **File safety** (CLAUDE.md decision 6): resolve symlinks and write to the real target; back up the original to
   `~/Library/Application Support/Tether/backups/claude-settings.json.<timestamp>` before the first change; write
   a temp file in the same folder and `rename` it (atomic), keeping the original's permissions; refuse and leave the
   file untouched if it doesn't parse or the top level isn't an object, or if `hooks` / an event isn't the expected
   type; re-check the modification time just before the rename to avoid clobbering a concurrent write by Claude Code.
   A missing settings.json is created (and Undo deletes it again, since "exactly" means absent).
10. **Install state** lives in `~/Library/Application Support/Tether/install-state.json`, per agent:
    `installed` (with helper path, backup path, post-install hash, events) or `declined` (after Undo or uninstall;
    **auto-install never runs again** for that agent). Auto-install runs on launch only when there's no record for
    the agent and the agent is detected (`~/.claude` exists, or `$CLAUDE_CONFIG_DIR`).
11. **`CLAUDE_CONFIG_DIR`:** a GUI app doesn't inherit shell variables, so the same login-shell probe from decision 6
    also reads `$CLAUDE_CONFIG_DIR`. Default `~/.claude`.
12. **UI:** after an auto-install, a small window opens listing the file and the events added (and any refused
    file, with the reason), with **Undo** and **OK**. The menu gets a "Claude Code hooks" section: state
    (Installed / Not installed / Couldn't install: reason) and Install or Uninstall. Uninstall records `declined`.
13. **The `dev-hook.sh` entries** (M2 open issue): the handoff said the installer should remove them. I'd rather not
    ship code that knows about a dev-only script that never reached users. Instead, step 0 removes them from your
    settings.json by hand (backed up, diff shown), which also gives the "fresh install" the done-when test needs.
    The script is deleted in the last code step.

## Files

```
TetherCore/Sources/TetherCore/
  JSON/OrderedJSON.swift                order-preserving parse + JSON.stringify-style print
  Protocol/Envelope.swift               (changed) Encodable; host.tty; process_chain[].flags
  Hook/HookHelper.swift                 stdin → envelope → socket, all injected
  Hook/ProcessInspector.swift           protocol + sysctl/proc_pidpath implementation
  Hook/SocketSender.swift               connect + send with timeout
  Install/ClaudeHookConfig.swift        pure: add/remove/repair our entries in an OrderedJSON doc
  Install/ClaudeVersion.swift           parse `claude --version`, per-event minimums
  Install/ConfigFileStore.swift         protocol + real impl: read, symlink resolve, backup, atomic write
  Install/InstallState.swift            install-state.json model
  Install/ClaudeInstaller.swift         orchestrates: detect, auto-install, undo, uninstall, repair
  Adapters/ClaudeCodeAdapter.swift      (changed) interactive from flags
  Sessions/SessionStore.swift           (changed) ignore non-interactive sessions
TetherCore/Tests/TetherCoreTests/
  OrderedJSONTests, HookHelperTests, ClaudeHookConfigTests, ClaudeVersionTests,
  ConfigFileStoreTests (temp dirs: symlinks, permissions, malformed), ClaudeInstallerTests, + updated tests
  Fixtures/claude-settings/*.json       existing-hooks, shared-matcher, malformed, empty, no-hooks-key, …
Tether/
  tether-hook/main.swift                new target
  Tether.xcodeproj/project.pbxproj      new target, Copy Files phase, dependency
  Tether/InstallNoticeView.swift        the notice window
  Tether/TetherApp.swift, AppDelegate.swift   hooks menu section, launch-time install/repair
docs/protocol.md                        §1: flags, tty, the helper replaces dev-hook.sh
docs/research.md                        §4.1: per-event minimum versions
README.md, CLAUDE.md                    install is automatic now; remove dev-hook instructions
scripts/dev-hook.sh                     deleted
```

## Steps

Each code step is a red→green TDD cycle (the `tdd` skill) followed by a small commit.

0. **Clean slate (with your OK).** Back up `~/.claude/settings.json`, remove the 13 `dev-hook.sh` entries, show you
   the diff. Until step 9, Tether gets no Claude events on this machine (it fails open, nothing breaks).
1. **Research:** minimum Claude Code version for each event in decision 5, from the changelog. Record in §4.1.
2. **`OrderedJSON`:** parse/print, byte-exact round trip of Claude-style files, escapes, numbers, empty containers.
3. **`Envelope` encoding + `HookHelper`:** envelope building, caps, no-socket exit, flags-only args (never values).
4. **`ProcessInspector` + `SocketSender`:** real implementations, tested against the test process itself and a
   temp-dir socket with the existing listener.
5. **Helper target:** `tether-hook` in the Xcode project, embedded in `Contents/Helpers`. Prove it by hand:
   pipe a fixture into the built helper and watch the session appear; then quit Tether and confirm it exits 0 at once.
6. **`ClaudeHookConfig` + `ClaudeVersion`:** add/remove/repair, idempotency, shared matcher groups, version gates,
   command quoting.
7. **`ConfigFileStore` + `InstallState` + `ClaudeInstaller`:** backup, symlink, permissions, malformed refusal,
   missing file, concurrent-change check, undo by backup vs surgical, declined never reinstalls, path repair.
8. **Headless:** adapter `interactive` from flags; store ignores non-interactive sessions.
9. **App UI + wiring:** launch-time detect/install/repair off the main thread, notice window, menu section. Update
   docs, delete `dev-hook.sh`. Build.
10. **Manual verification of "done when"** (table below, filled in when we get there).

## Open questions for you

1. ~~Is it OK that step 0 removes the `dev-hook.sh` entries by hand (decision 13)?~~ **Decided 2026-12-17: yes.**

## Progress

- **Step 0 done (2026-12-17).** Backed up `~/.claude/settings.json` to
  `~/Library/Application Support/Tether/backups/claude-settings.json.2026-12-17-before-m3`, then removed its
  `hooks` key (all 13 entries were `dev-hook.sh`; no other hooks). Claude events don't reach Tether until step 9.
- **Step 1 done.** Per-event minimum versions are in `docs/research.md` §4.1. Finding: since 2.1.101 an unknown
  event name no longer disables the whole settings file. Unknown version → install the events that predate 2.1
  (all except `StopFailure`, `PostToolUseFailure`, `Interrupt`).
- **Step 2 done.** `OrderedJSON` + `OrderedJSONDocument` (keeps indent unit and trailing whitespace; CRLF files
  aren't byte-exact, Undo covers them by restoring the backup). 65 tests pass.
- **Step 3 done.** `HookHelper` (envelope with raw payload bytes spliced in, ancestor chain, option-name flags,
  tty), `ProcessInspector`/`EnvelopeSender` protocols; schema updated in `docs/protocol.md` §1. 73 tests pass.
- **Step 4 done.** `DarwinProcessInspector` (sysctl; name from argv[0], because Claude's native binary is a
  version-named file behind a `claude` symlink) and `UnixSocketSender` (non-blocking connect with a 1 s poll,
  `SO_NOSIGPIPE`, `SO_SNDTIMEO`). 77 tests pass.
- **Step 5 done.** `tether-hook` command-line target (`Tether/tether-hook/main.swift`), linked to TetherCore,
  embedded in `Contents/Helpers` with code-sign-on-copy; signed `io.github.jmcconne10.tether.hook`, hardened runtime,
  `codesign --verify --deep --strict` passes. Proven by hand: a payload piped through the built helper reached the
  running app (exit 0, empty stdout). The "quit Tether, hooks still fine" check moves to the step 10 table.
- **Step 6 done.** `ClaudeVersion` + `ClaudeHookEvents` (unknown version → assume 2.0.x) and `ClaudeHookConfig`
  (single-quoted command, recognized by `.app/Contents/Helpers/tether-hook`; install reconciles: keep/repair the
  first Tether hook per event, drop duplicates and unwanted events; remove = install of no events). Known edge,
  tested: a user's own *empty* list for an event we hook is dropped on surgical uninstall (Undo of an unchanged file
  restores the backup bytes instead). 94 tests pass.
- **Step 7 done.** `ConfigFileStore` (symlink-aware, permission-keeping atomic writes; refuses to write or delete a
  file whose bytes changed since it was read; `create` uses `link()` so it never replaces a file that appeared),
  `InstallStateStore` (`install-state.json`), `ClaudeInstaller` (`launch`, `install`, `uninstall`). Added beyond the
  plan: **hooks removed by hand, or a deleted settings.json, count as declined** on the next launch, so launch never
  re-adds what the user took out (CLAUDE.md: never reinstall without the user asking). Undo restores the backup only
  when the file still has the bytes Tether last wrote; otherwise it removes our hooks surgically. 113 tests pass.
- **Step 8 done.** `HostInfo.agentProcess`; the adapter sets `interactive: false` for `-p`/`--print`, and
  `SessionStore` ignores those events. Documented in `docs/protocol.md` §4. 115 tests pass.
- **Step 9 done.** `ClaudeEnvironment` (login-shell probe for `claude` and `CLAUDE_CONFIG_DIR`, then
  `claude --version`, each with a timeout) and `CommandRunner`; app: `ClaudeHooks` model, `InstallNoticeController`
  (AppKit window with Undo/OK), a "Claude Code hooks" menu section with Install/Uninstall. README and CLAUDE.md
  updated; `scripts/dev-hook.sh` deleted (its `TETHER_RECORD_DIR` recording goes with it; M4 adds
  `tether-hook --record`). 119 tests pass; the app builds.
- **Step 10 done (2026-12-17).** All 9 manual checks pass. Row 1 found a bug: the notice opened behind other windows, because macOS may refuse
  `activate()` for a background agent app. Fixed: the notice floats (`.floating`) and uses `orderFrontRegardless()`.
  Retested and passing in row 7.
- **Next:** `/milestone-wrap`.

## Manual verification (step 10)

Before starting: `~/.claude/settings.json` has no hooks and there's no `install-state.json` (checked 2026-12-17). A
copy of the file is saved for byte comparison.

| # | Do | Expect | Result |
|---|---|---|---|
| 1 | Quit the running Tether (menu → Quit Tether), then run the new build (Claude launches it) | A "Tether connected to Claude Code" window lists `~/.claude/settings.json` and 11 events. Menu: "Claude Code hooks: installed". Click **OK** | Partial: menu correct and hooks work (this Claude session showed up), but the notice opened **behind** other windows. Fixed; retest in row 7 |
| 2 | Tell Claude "check row 2" | Claude confirms the file has only Tether's hooks added and a backup exists | Pass: backup is byte-identical to the original, non-hook settings unchanged, 11 events, permissions kept |
| 3 | `mkdir -p /tmp/tether-a && cd /tmp/tether-a && claude`, ask for something short | A `tether-a` row goes Working…, then Finished | Pass |
| 4 | In another terminal: `cd /tmp && claude -p "say hi"` | No new row appears | Pass |
| 5 | Menu → **Uninstall Claude Code Hooks** | Menu: "not installed". Claude confirms settings.json is byte-identical to the saved copy | Pass: byte-identical, permissions kept, record `declined` |
| 6 | Quit Tether and run it again | No notice; menu still "not installed"; file unchanged | Pass: no notice, file unchanged, still `declined` |
| 7 | Tell Claude "reset for the Undo test", then run Tether again | The notice appears again. Click **Undo**: the window closes, the menu says "not installed", and Claude confirms the file is byte-identical | Pass: with the fix the notice floats in front; Undo closed it, file byte-identical, `declined` |
| 8 | Menu → **Install Claude Code Hooks**, then quit Tether. In the `tether-a` session, send a prompt | Claude answers normally, with no hook errors or delay | Pass: Claude answered normally; hook command alone: exit 0, no output, 17 ms |
| 9 | Run Tether again | Hooks stay installed (no notice); the `tether-a` row appears on its next event | Pass: no notice, file unchanged, `tether-a` row reappeared |


## Handoff (2026-12-17)

**State:** Claude Code hooks reach Tether through the signed `tether-hook` helper in `Tether.app/Contents/Helpers/`.
On first launch Tether installs its hooks (11 events, version-gated) and shows a notice with Undo; the menu has
Install/Uninstall. Undo restores `settings.json` byte for byte when nobody else edited it, and Tether never
reinstalls by itself afterwards. Headless `claude -p` runs are ignored. 119 tests pass and the app builds.

**"Done when" check:**

| Criterion | Status | Evidence |
|---|---|---|
| Fresh install → hooks installed → notice shows the change → works | Met | Manual rows 1–4 and 7 (the notice opened behind other windows at first; fixed in `3d4cd29`, passed in row 7) |
| Undo restores settings.json exactly, and a relaunch doesn't reinstall | Met | Rows 5–7: `cmp` against a copy saved before launch; relaunch left the file and the `declined` record alone |
| Malformed-file and symlink tests pass | Met | `swift test --package-path TetherCore`: 119 tests passed, 2026-12-17 (`ClaudeInstallerTests`, `ConfigFileStoreTests`) |

**Open issues:**
- The owner's hooks point at the DerivedData build (`…/Build/Products/Debug/Tether.app/…`). Path repair on launch is
  unit tested but hasn't been seen on a real move; check it the first time Tether runs from `/Applications`. Two
  copies of Tether (a dev build and a release) would keep rewriting the path to whichever launched last.
- Not checked by hand: the `CLAUDE_CONFIG_DIR` login-shell probe, the "version unknown" path (fewer events),
  and a refused (malformed) settings file in the real app. Unit tests cover the logic.
- `PostToolUseFailure`'s minimum version (2.1.119) is its first changelog mention, not a confirmed "added in".
- Known edges, tested and documented: a user's own empty list for an event we hook is dropped on surgical
  uninstall; CRLF files aren't byte-exact on surgical uninstall. Undo of an unchanged file restores the backup
  instead, so neither shows in the common case.
- Each install writes a new backup to `~/Library/Application Support/Tether/backups/`; nothing prunes them.
- M2 recordings with real prompts are still in `~/Library/Application Support/Tether/recordings/`. Delete when no
  longer useful.
- The branch isn't merged into `main` or pushed.
- Carried from M1/M2: the cross-user peer check can't be unit tested; one connection at a time on the socket (→ M9).

**Deferred:**
- `tether-hook --record` (payload recording, which lived in the deleted `dev-hook.sh`) → **M4**.
- Antigravity installer: reuse `OrderedJSON`, `ConfigFileStore`, `InstallStateStore` and the reconcile approach of
  `ClaudeHookConfig` for `~/.gemini/config/hooks.json` → **M5**. Its command needs an `agent` argument, which
  `ClaudeHookConfig.command(helperPath:agent:)` already takes.
- A real Settings window (the menu section stands in) → with M6/M7.
- Release signing, notarization, `/Applications` install → **M10**.

**Tried and abandoned:**
- Naming processes from the executable path (`proc_pidpath`): Claude's native binary resolves to a file named
  after its version, so the helper uses argv[0].
- Re-encoding the payload inside the helper: it would change number spelling and key order; the helper splices
  the raw bytes into the envelope instead.

**Next:** start the next session with `/milestone-start`, which finds M4 in the §8 table and reads this handoff.

**Starter prompt for M4** (fallback):

```
Start milestone M4 from docs/research.md §8 ("Antigravity spike", research code that's thrown away). Read
CLAUDE.md, the §8 M4 row, docs/research.md §4.2, docs/protocol.md, docs/adr/ (especially 0003), and the Handoff
section of .claude/plans/2026-12-17-m3-helper-claude-installer.md first. Note: the helper is
Tether.app/Contents/Helpers/tether-hook and has no --record mode yet. Plan before writing any code: give me the
plan, save it to .claude/plans/, and wait for my approval. Work on a new branch off main (merge
m3-helper-claude-installer first if it isn't merged yet).
```
