# M5: Antigravity adapter + installer

Branch: `m5-antigravity-adapter` (off `main` at `89391b6`, after M4 was fast-forwarded into `main`).

## Goal

Antigravity sessions from the App, the IDE and the CLI show up in Tether next to Claude Code sessions, with alerts
for *finished*, *needs input* and *probably waiting for approval*. Tether installs its own hooks into
`~/.gemini/config/hooks.json` with the same safety rules as the Claude installer, and is even stricter, because a
malformed hooks.json silently disables every hook the user has.

**Done when** (from `docs/research.md` §8, made checkable):
1. On a Mac where Antigravity is installed, first launch adds one `"tether"` entry to `~/.gemini/config/hooks.json`, shows
   the notice listing the change, and **Undo** restores the file byte for byte (or deletes it if Tether created it).
   A relaunch after Undo doesn't reinstall.
2. A conversation in each of the App, the IDE and the CLI appears in the menu alongside Claude sessions, labeled with
   its product, and reaches *finished* when it's done.
3. `ask_question` shows *needs input* in all three products.
4. A command that prompts for approval shows *probably waiting for approval* (labeled as a guess) about
   `WaitMsBeforeAsync` + 1 s after the prompt appears. Approving or denying clears it. A slow command that runs without
   a prompt doesn't raise it.
5. Turning the inference setting off stops those alerts.
6. A subagent's conversation rolls up into its root's row: no separate row, and no early *finished* while the parent is
   still working.
7. `agy -p` (headless) never creates a session.
8. Installer unit tests cover existing hooks, malformed files, unexpected shapes, symlinks and repeated installs, and
   all tests pass (`swift test --package-path TetherCore`). The app builds.

## Out of scope

- The notch UI and polished product labels (M6). M5 shows the product as plain text in the menu row.
- Sounds and notifications (M7), jump back (M8), approve/deny from the notch (M9, and the Antigravity approver
  experiment, which is "Later").
- Workspace hooks files (`.agents/hooks.json`) and plugin hooks: Tether only manages the global file.
- Concurrent socket connections (carried from M3 → M9). Antigravity hooks don't block, so one at a time is fine.
- Backup pruning and verifying path repair after a real app move (carried from M3; still open).

## Key decisions

1. **Envelope gets an optional `hook_event` field.** The hook command passes `--event <name>` (App versions before 2.38
   send no `hookEventName`). The helper copies the argument, reduced to letters, digits and underscores, into
   `"hook_event"` in the envelope and still doesn't interpret it. The adapter prefers the payload's `hookEventName` and
   falls back to `hook_event`. Added to the `docs/protocol.md` §1 schema. The Claude hook command is unchanged.

2. **`AntigravityAdapter` follows the `docs/protocol.md` §4 table as validated in M4.** Session id = `conversationId`;
   `parent_id` = `rootConversationId` when it differs; `cwd`, `workspace_paths` and `transcript_path` copied over.
   `product` comes from `host.process_chain`: `language_server` with `Antigravity` above it → `antigravity-app`; `agy`
   with `Antigravity IDE Helper (Plugin)` above it → `antigravity-ide`; `agy` otherwise → `antigravity-cli`; unknown →
   left out. Headless (`-p`, `--print`, `--prompt` on `agy`) → `interactive: false`. **Every** `PreInvocation` maps to
   `turn.started`; `PostInvocation` maps to nothing. *(Corrected in step 4: the plan first ignored PreInvocations after
   `invocationNum == 0`, but the M4 timelines show a command going async sends the next PreInvocation at +0.1 s and
   `Stop` only 1.7-3.5 s later, after the 11 s guess. Ignoring them would false-alarm on every slow command.)*

3. **The approval-wait inference is agent-agnostic in the core.** The adapter puts a hint on `tool.started`:
   `tool.infer_approval_after_ms` = `args.WaitMsBeforeAsync` + 1000, or 11000 when the arg is missing or not a number
   (ADR 0003). An `ApprovalWaitTracker` (pure value type, injected clock) keeps one deadline per session; any later event
   for that session clears it. `SessionStore` owns the tracker, offers `nextApprovalDeadline` and `fireDueApprovalWaits()`,
   which applies an `attention.permission` event with `confidence: inferred`. The app runs one task that sleeps until the
   next deadline and is rescheduled after each event. The core never looks at Antigravity fields, so a future agent
   with the same gap only needs its adapter to set the hint. The field is added to `docs/protocol.md` §2.

4. **Sessions remember whether their alert is a guess.** `Session` gets `attentionIsInferred` (true only while the state
   came from an inferred event). The menu shows "probably waiting for approval" for it, and "needs permission" otherwise.

5. **Inference setting:** a `UserDefaults` bool, on by default (§9 decision 3), toggled in the menu ("Guess when
   Antigravity is waiting for approval"). Turning it off clears pending deadlines and any inferred alert that's showing.

6. **Subagent roll-up.** Child conversations (with `parent_id`) aren't listed. The root's row shows the most urgent
   *attention* state in the tree (`needsPermission` or `needsInput`) if there is one, otherwise the root's own state,
   with one exception: if the root is *working* only because of a `Stop` with `fullyIdle: false`, and every child has
   since stopped with `fullyIdle: true`, the row shows *finished*. That covers the App run in M4, where the parent's
   last `Stop` stayed `fullyIdle: false`. A child's own *finished* never alerts by itself. Marking the root as seen
   marks its children too. The rule lives in `SessionStore` with unit tests built from the M4 subagent sequence.

7. **Cleanup for Antigravity.** The App's agent PID is `language_server`, which outlives every conversation, so "PID
   alive → keep forever" would keep App sessions around indefinitely. `SessionStore` gets a cleanup policy per agent:
   for `antigravity`, a dead PID still removes the session, but a live PID doesn't exempt it from the 1-hour idle timeout.
   Also, because cancelling sends no hook, a session stuck in *working* with no events for a stale timeout goes back to
   *idle* (proposed 10 minutes; open question 1). Claude Code keeps its current rules.

8. **Installer: extract the shared engine, keep Claude's behavior identical.** `ClaudeInstaller`'s file handling
   (read, refuse malformed, back up, atomic write, `install-state.json`, SHA-256 restore on Undo, "removed by hand =
   declined") moves into a generic `HookInstaller` driven by a small `HookConfigFormat` protocol (detect, reconcile,
   remove, list Tether's events, backup file prefix). `ClaudeHookConfig` and a new `AntigravityHookConfig` implement
   it. The existing Claude installer tests must pass unchanged. That's the check that the refactor is safe.

9. **`AntigravityHookConfig`** manages exactly one top-level entry, `"tether"`:
   ```json
   "tether": {
     "SessionStart":  [ { "type": "command", "command": "f='…/tether-hook'; [ -x \"$f\" ] || exit 0; exec \"$f\" antigravity --event SessionStart", "timeout": 5 } ],
     "PreInvocation": [ … --event PreInvocation … ],
     "PreToolUse":    [ { "matcher": "*", "hooks": [ … --event PreToolUse … ] } ],
     "PostToolUse":   [ { "matcher": "*", "hooks": [ … --event PostToolUse … ] } ],
     "Stop":          [ … --event Stop … ]
   }
   ```
   No `PostInvocation` hook: the adapter ignores it, and skipping it saves a helper launch on every model call.
   Reconciling rewrites the whole `"tether"` entry, so a moved app or a changed event list is repaired in one step.
   A `"tether"` entry that holds no `tether-hook` command isn't ours: refuse and leave the file alone.
   `ClaudeHookConfig.command` gains an `extraArguments` parameter for `--event <name>`.

10. **Stricter validation (because a bad file disables all hooks).** Before writing, both the existing document and the
    result must pass a validator for the documented schema: top level is an object; each entry is an object; `enabled`,
    if present, is a bool; `PreToolUse`/`PostToolUse` are arrays of `{matcher: string, hooks: [handler]}`; the other
    four known events are arrays of handlers; a handler has `type: "command"` and a string `command`, with an optional
    number `timeout`. Unknown keys are allowed (future Antigravity versions), but known keys with the wrong shape cause
    a refusal that names the part. After writing, the bytes are read back and parsed once more as a last check.

11. **Detection:** Antigravity counts as installed when any of `~/.gemini/antigravity`, `~/.gemini/antigravity-ide` or
    `~/.gemini/antigravity-cli` exists (`~/.gemini` alone also belongs to Gemini CLI). If `~/.gemini/config/` is missing,
    the installer creates it (0755) along with the file. There's no version gating: `--event` makes every event work on
    old and new versions.

12. **App shell:** `ClaudeHooks` becomes a generic `AgentHooks` (one instance per agent, holding a `HookInstaller`); the
    install notice takes the agent's display name and the file's path; the menu gets a hooks section per agent.

## Files

TetherCore (all test-first with the `tdd` skill):
- `Protocol/Envelope.swift`: `hookEvent` field. `Protocol/TetherEvent.swift`: `product`, `session.parentID`,
  `session.workspacePaths`, `tool.inferApprovalAfterMs`, if not already there.
- `Hook/HookHelper.swift`: pass `--event` into the envelope (not just into recordings).
- `Adapters/AntigravityAdapter.swift` (new).
- `Sessions/ApprovalWaitTracker.swift` (new), `Sessions/Session.swift`, `Sessions/SessionStore.swift`: inference,
  roll-up, per-agent cleanup.
- `Install/HookInstaller.swift` (new, extracted from `ClaudeInstaller.swift`), `Install/HookConfigFormat.swift` (new),
  `Install/ClaudeInstaller.swift` (thin), `Install/ClaudeHookConfig.swift` (`extraArguments`),
  `Install/AntigravityHookConfig.swift` (new), `Install/AntigravityHooksValidator.swift` (new),
  `Install/AntigravityEnvironment.swift` (new: detection and paths).
- Delete `Hook/PayloadRecorder.swift.new` (empty file committed by mistake in M4).
- Tests: `AntigravityAdapterTests`, `ApprovalWaitTrackerTests`, `SessionStoreTests` (roll-up, inference, cleanup),
  `AntigravityHookConfigTests`, `AntigravityHooksValidatorTests`, `AntigravityInstallerTests`, `EnvelopeTests`,
  `HookHelperTests`; extend `AntigravityFixtureTests` to run each fixture through the adapter.

App (`Tether/Tether/`, verified by hand):
- `ClaudeHooks.swift` → `AgentHooks.swift`; `InstallNotice.swift` (agent name); `AppDelegate.swift` (Antigravity adapter
  in the pipeline, second installer, approval-deadline task, cleanup policies); `TetherApp.swift` (product label,
  "probably waiting for approval", inference toggle, per-agent hooks sections).

Docs:
- `docs/antigravity-decisions.md` (new, owner request 2026-12-18): one entry per Antigravity-dependent decision (type,
  reason, how to re-check, status). Update each entry's Status as its step lands.
- `docs/protocol.md`: §1 `hook_event`; §2 `tool.infer_approval_after_ms`; §3 inferred state, roll-up, Antigravity
  cleanup; §4 drop "M5 adds" wording.
- `docs/research.md` §4.2: whether hooks.json is re-read live (step 9).
- `CLAUDE.md`: status line; Commands (how to reset the Antigravity install, send a test Antigravity event).

## Steps

1. **Envelope `hook_event` (TDD).** Helper writes it from `--event`; `Envelope` decodes it. Delete the stray
   `PayloadRecorder.swift.new`. Update protocol §1.
2. **`AntigravityAdapter` (TDD)** from the 19 fixtures: every mapping row, `invocationNum`, `fullyIdle`, the documented
   `USER_CANCELED`/`ERROR`, product detection from process chains, headless, `parent_id`, the approval hint (both the
   arg and the fallback). Register it in `HookPipeline` in the app.
3. **`ApprovalWaitTracker` + inferred state in `SessionStore` (TDD)** with an injected clock: deadline set, cleared by
   any event, fires once, inferred flag on the session, a reported event replaces a guess, setting off clears.
   Update protocol §2 and §3.
4. **Roll-up and per-agent cleanup in `SessionStore` (TDD)** from the M4 subagent sequence (both the 2-of-3 shape and the
   App shape), plus the stale-working timeout.
5. **Extract `HookInstaller` (refactor).** Move the shared logic out of `ClaudeInstaller`; all existing Claude installer
   tests pass unchanged before anything Antigravity-specific is added.
6. **`AntigravityHookConfig` + validator (TDD):** empty or missing file, other entries kept byte for byte, an existing
   `"tether"` entry repaired, a foreign `"tether"` entry refused, wrong shapes refused with the part named, idempotent
   re-runs, removal leaves exactly the other entries.
7. **Antigravity installer (TDD)** through `HookInstaller`: detection, creating `~/.gemini/config/`, backup, symlinked
   file, malformed file untouched, Undo restores bytes, delete-if-created, removed by hand → declined.
8. **App wiring.** `AgentHooks`, generalized notice, menu (product label, guess label, toggle, Antigravity hooks section),
   the approval-deadline task, cleanup policies. Build.
9. **Manual verification (you).** I'll pause here with a checklist; the results go in the table below.
10. **Docs and Progress.** Protocol, research, CLAUDE.md Commands; then stop for `/milestone-wrap`.

### Manual verification (step 9)

| # | Check | App | IDE | CLI |
|---|---|---|---|---|
| 1 | First launch: notice lists `~/.gemini/config/hooks.json` and the events; file has one `"tether"` entry | Pass | n/a | n/a |
| 2 | Are hooks picked up without restarting the product? (records the open question from M4) | Pass: yes, no restart needed | | |
| 3 | Plain prompt → *working* → *finished*, product label right | Pass | Pass | Pass |
| 4 | `ask_question` → *needs input*; answering → *working* | Pass | Pass | Pass |
| 5 | Prompted command, wait ~20 s → *probably waiting for approval* ~11 s after the prompt; approve clears it | Pass | Pass | n/a (CLI ran it without asking, as in M4; no false guess) |
| 6 | Prompted command, deny → guess clears | Pass | Pass | n/a (no prompt) |
| 7 | `sleep 15` run without a prompt → no guess | Pass | Pass | Pass |
| 8 | Subagent → one row; no *finished* before the parent's answer | Pass | Pass | Pass |
| 9 | Cancel mid-turn → stays *working*, back to *idle* after the stale timeout | Pass (essay cancelled, idle after 10 min) | | |
| 10 | Inference toggle off → step 5 gives no alert | Pass | | |
| 11 | `agy -p "hi"` → no session | n/a | n/a | Pass |
| 12 | Undo in the notice → hooks.json restored exactly (or deleted); relaunch doesn't reinstall | Pass via menu Uninstall (OK had been clicked): file deleted, record `declined`, relaunch didn't reinstall | n/a | n/a |
| 13 | Claude Code still works alongside (one prompt → *finished*) | Pass | | |

## Open questions

1. **Stale-working timeout.** *Decided 2026-12-18: 10 minutes (owner).* Cancelling an Antigravity turn sends no hook, so the session stays *working*. Proposed:
   after 10 minutes with no event, a *working* Antigravity session goes back to *idle*. The cost: a command that runs
   silently for over 10 minutes would show *idle* while it's still running. Is 10 minutes right?

## Progress

- **Step 1 done** (2026-12-18): `--event <name>` now reaches the envelope as `hook_event` (sanitized with
  `PayloadRecorder.safeName`; left out when empty), and `Envelope.hookEvent` decodes it. 1 new parameterized test,
  130 pass. Protocol §1 schema and the §4 note updated. Stray `PayloadRecorder.swift.new` deleted.
  **Next:** step 2, `AntigravityAdapter`.
- **Added** (owner request, mid step 2): `docs/antigravity-decisions.md`, a register of every decision that depends
  on Antigravity's behavior, for re-checking after Antigravity updates; linked from CLAUDE.md.
- **Step 2 done** (2026-12-18): `AntigravityAdapter` built test-first in 5 slices (kinds; session details and parent;
  tool fields; approval hint; Stop outcomes; product, headless, `hook_event` fallback). `TetherEvent.Tool` gained
  `inferApprovalAfterMs` (`infer_approval_after_ms`). Registered in the app's `HookPipeline`; app builds. 149 tests pass.
  Deviations: a `WaitMsBeforeAsync` outside 0-10 min uses the 11 s fallback (guards against nonsense values). Two test
  corrections, both said at the time: the PreToolUse row moved out of the tool-fields table (it carries the hint), and
  the session-details test gained the product. **Next:** step 3, `ApprovalWaitTracker`.
- **Step 3 done** (2026-12-18): inferred approval waits in `SessionStore` (`pendingApprovals`, `nextApprovalDeadline`,
  `fireDueApprovalWaits()`, `inferApprovalWaits` setting) and `Session.attentionIsInferred` / `withdrawingGuess`. 10 tests
  in `ApprovalGuessTests`, 159 pass. Protocol §2 (`infer_approval_after_ms`) and §3 (state row) updated.
  Deviation: no separate `ApprovalWaitTracker` type; a dictionary in the store does the job with less code. Deadlines
  are measured from the store clock when the event arrives (`received_at` is whole seconds). **Next:** step 4, roll-up and
  per-agent cleanup.
- **Step 4 done** (2026-12-18). **Finding** first (2026-12-18), from the M4 scratchpad recordings (metadata-only timelines in this
  session's scratchpad): a slow command going async sends PostInvocation + PreInvocation at `WaitMsBeforeAsync` + 0.1 s
  and `Stop` 1.7-3.5 s later (App, IDE). Fixed: every PreInvocation → `turn.started`; replay test of the App timeline
  added. ADR 0003, protocol §4, research §4.2 and the register (A4, B1, C2, C3) corrected. 161 tests pass. The same
  timelines confirm the roll-up rule (decision 6): in the App run the parent's last Stop (fullyIdle false) came 0.4 s
  *before* the child's final Stop.
  Then roll-up (`Session.parentID`, `rolledUp`, `waitingOnBackground`, `turnEnded`, `finishingBackgroundWork`;
  `SessionStore.rows` feeds `sortedSessions` and `mostUrgentState`; `markSeen` cascades) and per-agent cleanup
  (`CleanupPolicy`, `.antigravity` = live PID doesn't keep, 10 min stale working → idle; sweep also drops pending guesses
  of removed sessions). `SessionRollUpTests` (9) and `CleanupPolicyTests` (5); 174 pass. Protocol §3 updated.
  A "done" subagent is one whose last event ended its turn (`turnEnded`), so a child that has only sent SessionStart
  doesn't count. **Next:** step 5, extract `HookInstaller`.
- **Step 5 done** (2026-12-18): file handling moved from `ClaudeInstaller` into `HookInstaller`, driven by the
  `HookConfigFormat` protocol (`agent`, `configPath`, `backupName`, `isDetected`, `installing`, `removing`,
  `tetherEvents`). `ClaudeHookFormat` + a thin `ClaudeInstaller` keep the old API; `ClaudeHookConfig.ShapeError` is now an
  alias of `HookConfigShapeError`. No test file changed; 174 pass; app builds. One addition: creating a missing config
  file also creates its folder (0755), for `~/.gemini/config/`. **Next:** step 6, `AntigravityHookConfig` + validator.
- **Step 6 done** (2026-12-18): `AntigravityHookConfig` (install in place or at the end, refuse a foreign `"tether"`
  entry, remove only ours, list events) with `validate` in the same file instead of a separate validator type.
  `ClaudeHookConfig.command` gained `extraArguments`. 4 test functions plus 2 tables (17 cases); 182 pass.
  **Next:** step 7, Antigravity installer.
- **Step 7 done** (2026-12-18): `AntigravityHookFormat` (detection by product folder, `~/.gemini/config/hooks.json`,
  backups named `antigravity-hooks.json.<time>`), driven by `HookInstaller`; no `AntigravityEnvironment` type was needed
  (the app passes `~/.gemini`). 2 red/green tests for the format, then 8 guard tests (existing file, permissions, backup,
  malformed / schema / foreign refusals, Undo restore and delete, edit-then-Undo, moved app, removed by hand, symlink),
  green on first run as expected. 192 pass. Undo leaves a `config/` folder Tether created (only the file is removed).
  **Next:** step 8, app wiring.
- **Step 8 done** (2026-12-18): `ClaudeHooks` → `AgentHooks` (one per agent, takes an installer factory); the notice is
  per agent with one window each (both may appear on a first launch, offset); `AppDelegate` runs both installers, the
  Antigravity cleanup policy, the saved inference setting and `scheduleApprovalCheck` (sleeps until
  `nextApprovalDeadline`, rescheduled after each event); the menu shows "Probably waiting for approval", an agent/product
  label per row, a hooks section per agent and the toggle. `Session.product` added test-first. CLAUDE.md Commands:
  install state per agent, Antigravity test event. 193 pass; app builds. **Next:** step 9, manual verification (owner).
- **Step 9 in progress** (2026-12-18): #1 pass; App #3-#5 pass; IDE #3-#8 pass. Setup issue: M4's cleanup had deleted
  `~/tether-probe`, so it was recreated with a README. Finding: a cancel during an approval prompt leaves the guess showing
  (no hook on cancel). Owner decided to document it, not change code: register C4, protocol §4 note. To fix after the
  checklist: the notice says "The original file is backed up" even when Tether created the file (no original).
  #9 (essay cancelled, 10-minute wait) running.
- **Step 9 done** (2026-12-18): every check passes (table above); CLI #5 and #6 n/a because the CLI didn't prompt. #12
  was done through the menu's Uninstall because the notice had been dismissed with OK. hooks.json changes take effect
  without restarting Antigravity (#2; research §4.2).
- **Step 10 done** (2026-12-18): notice wording fixed test-first: `HookInstaller.Change.createdFile`, and the notice says
  "Tether created it. Undo deletes it again" instead of promising a backup (1 new test, 1 expectation corrected; 194
  pass; app builds). Docs were updated as each step landed (protocol §1-§4, ADR 0003, research §4.2, CLAUDE.md Commands,
  register). **Next:** `/milestone-wrap`.

## Handoff (2026-12-18)

**State:** Antigravity App, IDE and CLI sessions show in Tether's menu next to Claude Code sessions, with *finished*,
*needs input* and *probably waiting for approval* (a labeled guess, with a menu toggle). Tether installs one `"tether"`
entry in `~/.gemini/config/hooks.json` with a notice and Undo, on the same `HookInstaller` engine as Claude Code.
194 tests pass, the app builds, and every manual check passed. Branch `m5-antigravity-adapter` isn't merged or pushed.

**"Done when" check:**

| Criterion | Status | Evidence |
|---|---|---|
| 1. First launch installs, notice, Undo restores, no reinstall | Met | Manual #1, #12 (via menu Uninstall); `AntigravityInstallerTests` |
| 2. App, IDE, CLI sessions alongside Claude, product label, *finished* | Met | Manual #3 all three, #13 |
| 3. `ask_question` → *needs input* in all three | Met | Manual #4 |
| 4. Approval guess ~11 s after the prompt, cleared by approve or deny, none for slow commands | Met (App, IDE); CLI never prompted | Manual #5-#7; `ApprovalGuessTests` incl. the recorded App timeline |
| 5. Setting off stops guesses | Met | Manual #10; `ApprovalGuessTests` |
| 6. Subagent rolls up, no early *finished* | Met | Manual #8 all three; `SessionRollUpTests` from the M4 orderings |
| 7. `agy -p` never creates a session | Met | Manual #11; `AntigravityAdapterTests` |
| 8. Installer tests and full suite pass, app builds | Met | 194 pass, build succeeded (2026-12-18) |

**Open issues:**
- A cancel during an approval prompt leaves the guess showing until the next event in that conversation or the 1-hour
  cleanup (register C4). Owner chose to document, not fix.
- `USER_CANCELED` and `ERROR` are mapped but still never observed; the App 2.9.1 payload shape is still unrecorded.
- On the owner's Mac the Antigravity hooks are **uninstalled** (`declined`) after check #12; reinstall from the menu.
- `~/tether-probe` was recreated with a README for the checks; delete it when no longer useful.
- The M4 raw recordings used for the timelines are in another session's scratchpad
  (`/private/tmp/claude-501/s/661056684635/scratchpad/m4/`), cleared on reboot. The facts are in research §4.2 and the
  register; the M2 Claude recordings are still in `~/Library/Application Support/Tether/recordings/`.
- Carried from M3: backups aren't pruned; path repair after a real app move is unverified; one socket connection at a
  time (→ M9). Undo leaves a `~/.gemini/config/` folder that Tether created (only the file is removed).

**Deferred:**
- Showing product labels and several sessions well → **M6** (the menu row shows plain text today; the menu bar icon
  shows only the single most urgent state, so a Claude *finished* can hide Antigravity's state, as the owner noticed).
- Sounds and notifications per attention event → **M7**.
- Clicking a row to dismiss a guessed approval wait (C4) → only if it becomes a nuisance.

**Tried and abandoned:**
- Ignoring PreInvocation after `invocationNum == 0`: the M4 timelines show a command going async sends the next
  PreInvocation at `WaitMsBeforeAsync` + 0.1 s and `Stop` 1.7-3.5 s later, after the 11 s guess. Every PreInvocation
  now counts as work (ADR 0003 evidence corrected).
- A separate `ApprovalWaitTracker` type and validator file: a dictionary in `SessionStore` and `validate` inside
  `AntigravityHookConfig` were enough.

**Next:** start the next session with `/milestone-start`, which finds M6 in the §8 table and reads this handoff.

**Starter prompt for M6** (fallback):

```
Start milestone M6 from docs/research.md §8 ("Notch UI"). Read CLAUDE.md (especially decision 7, "Notch window"),
the §8 M6 row, docs/protocol.md §3, docs/adr/, docs/antigravity-decisions.md, and the Handoff section of
.claude/plans/2026-12-18-m5-antigravity-adapter.md first. Plan before writing any code: give me the plan, save it to
.claude/plans/, and wait for my approval. Work on a new branch off main (merge m5-antigravity-adapter first if it
isn't merged yet).
```
