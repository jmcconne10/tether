# M4: Antigravity spike (plan)

- **Date:** 2026-12-18
- **Branch:** `m4-antigravity-spike` (off `main`, after fast-forwarding M3 into it)
- **Source:** `docs/research.md` §8 (M4 row), §4.2, §9 (decision 3); ADR 0003; `docs/protocol.md` §4; M3 Handoff
- **Status:** Approved 2026-12-18

## Goal

Learn how Antigravity's hooks really behave in the App, the IDE and the `agy` CLI, from real payloads, before
writing the adapter (M5). The spike code that does the analysis gets thrown away. The recorder itself stays,
because the M3 Handoff moved `tether-hook --record` here and future agents will need it too.

**Done when** (from §8): fixtures are saved, §4.2 and `docs/protocol.md` §4 are updated with facts, and a
decision has been made on the approval-wait approach (ADR 0003's threshold, or a change to the ADR).

**Out of scope:** the `AntigravityAdapter`, the installer, the inferred-approval timer and any UI (all M5).
Changes to `SessionStore`. Reading undocumented internals such as `transcript.jsonl` contents,
`daemon/hub_*.json` or `conversation_summaries.db` (CLAUDE.md 5). The only exception is reading key *names* or
version numbers to settle the version puzzle, labeled as such.

## Questions the spike must answer

1. **Approval waits (the main one).** Does `PreToolUse` fire *before* the approval prompt, or only after the
   user approves? If it fires after, ADR 0003's heuristic can't work and needs a new decision. If before,
   what are the PreToolUse→PostToolUse gaps for (a) prompted commands, approved after a deliberate wait,
   (b) auto-run tools such as `read_file`, and (c) slow auto-run commands (`sleep 15`)? What threshold
   separates (a) from (b) without too many false alarms on (c)? What happens on **deny**: a `PostToolUse` with an
   `error`, or nothing?
2. **`Stop`:** `fullyIdle`, `terminationReason` (`NO_TOOL_CALL`, `USER_CANCELED`, `ERROR`) and
   `continuationActive`, as seen on a normal finish, a cancel and (if one can be caused) an error.
3. **`ask_question`:** does it arrive as `PreToolUse` with `toolCall.name == "ask_question"`, and when does
   `PostToolUse` arrive (after the user answers?).
4. **Subagents:** `rootConversationId` vs `conversationId` for an `invoke_subagent` call. Does the subagent get
   its own `SessionStart` and `Stop`?
5. **Turn start:** is `PreInvocation` + a changed `lastUserInput` a reliable turn start? Does `SessionStart`
   fire once per conversation, and on resume?
6. **Product detection:** do the `transcriptPath` prefixes (`antigravity`, `antigravity-ide`,
   `antigravity-cli`) and the helper's `host.process_chain` identify App, IDE and CLI?
7. **Versions:** do `rootConversationId` and `PostToolUse.result` appear in all three products installed here
   (App 2.9.1, IDE 2.10.0, CLI 1.6.0)? That settles whether the docs' "App v2.38.0+" means the language-server
   version.
8. **Hook mechanics:** a top-level `"tether"` entry works alongside others; a hook that prints nothing and exits 0
   is harmless; the cwd and environment the hook runs with; whether hooks.json is re-read live or needs a restart.

## Key decisions in this plan

1. **`tether-hook <agent> --record`** writes each payload, wrapped in the normal v1 envelope, to
   `~/Library/Application Support/Tether/recordings/<agent>/<received_at_ms>-<hookEventName>.json` (directory
   `0700`, files `0600`). It doesn't touch the socket, so the app needs no Antigravity support yet. It still
   always exits 0 with no output, and any write failure is silent. Timing: the envelope's `received_at` is
   whole seconds, which is too coarse for gap measurement, so the record mode adds a `recorded_at_ms` field
   to the file (a recording field only, not part of the protocol). The logic goes in `HookHelper` with unit
   tests (`tdd`), and `main.swift` only passes the flag through.
2. **hooks.json by hand, no installer.** I add one top-level `"tether"` entry to `~/.gemini/config/hooks.json`
   (the file doesn't exist yet, so I create it), hooking all six events, with `matcher: "*"` on the tool events.
   The command has the CLAUDE.md fail-open shape and points at the DerivedData build:
   `f='…/Tether.app/Contents/Helpers/tether-hook'; [ -x "$f" ] || exit 0; exec "$f" antigravity --record`,
   `"timeout": 5`. At the end of the milestone I delete the file again (it didn't exist before), so no
   Antigravity hooks are left behind until M5's installer.
3. **Privacy of recordings.** Raw recordings contain prompts, tool args and results. They stay in the
   gitignored support folder. Committed fixtures in `TetherCore/Tests/TetherCoreTests/Fixtures/antigravity/`
   are **scrubbed copies**: prompts, args, results and home paths are replaced by placeholders, structure and
   keys are kept. I scrub them with a jq filter and you look over them before they're committed.
4. **Analysis is throwaway.** The scripts that pair PreToolUse/PostToolUse by `toolCall.id` and print gaps are
   jq one-offs in the scratchpad, not committed. Their results (a table of gaps) go into `docs/research.md` §4.2.
5. **Scenarios are scripted** so the timing data is comparable across products. You run them; I give you a
   checklist with exact prompts. To force a real approval prompt, the scenario uses a command that isn't in
   your Antigravity allow list (e.g. `touch /tmp/tether-probe-<n>`), and you approve it after counting to ~20.

## Files

- `TetherCore/Sources/TetherCore/Hook/HookHelper.swift`: parse `--record`, build the recording file.
- `TetherCore/Sources/TetherCore/Hook/PayloadRecorder.swift` (new): writes the file (injected file system and clock).
- `TetherCore/Sources/TetherCore/SupportPaths.swift`: `recordingsDirectory(agent:)`.
- `TetherCore/Tests/TetherCoreTests/HookHelperTests.swift`, `PayloadRecorderTests.swift` (new).
- `Tether/tether-hook/main.swift`: pass the flag.
- `~/.gemini/config/hooks.json` (outside the repo; created, then deleted at the end).
- `TetherCore/Tests/TetherCoreTests/Fixtures/antigravity/*.json` (scrubbed).
- `docs/research.md` §4.2 (facts, timing table, version answer), `docs/protocol.md` §4 (Antigravity table
  validated, notes like the Claude ones), ADR 0003 (threshold, or superseded by a new ADR if the heuristic fails).

## Steps

1. **Recorder (TDD).** `--record` in `HookHelper` + `PayloadRecorder`, unit tests for: file name and location,
   permissions, `recorded_at_ms`, invalid payloads skipped, unwritable directory doesn't crash, no socket use.
   Build the app so the helper in `Contents/Helpers` has the flag.
2. **Install the probe hook** in `~/.gemini/config/hooks.json` by hand (show you the file first). Smoke test
   with `agy` from a terminal (one trivial prompt) and confirm a recording lands.
3. **Manual recording session (you).** For each of App, IDE, CLI, run the checklist: plain answer; a
   `read_file`; a prompted command approved after ~20 s; a prompted command denied; `sleep 15` auto-run (if your
   policy allows it, otherwise approved immediately and noted); an `ask_question`; a cancel mid-turn; a
   subagent; a second turn in the same conversation; resuming an old conversation. I pause here for you.
4. **Analyze.** Pair events, compute gaps, answer questions 1–8, note anything surprising.
5. **Fixtures.** Scrub and save one fixture per distinct event shape (per product where they differ). You
   review them.
6. **Write up.** Update §4.2 (move items from "speculation" to "observed", with the timing table),
   `docs/protocol.md` §4, and ADR 0003 (threshold value, or a new ADR if the heuristic doesn't work).
7. **Clean up.** Delete `~/.gemini/config/hooks.json`. Keep or delete raw recordings (your call), then wrap with
   `/milestone-wrap`.

## Open questions

1. Should the raw recordings be kept after the milestone (gitignored, local only) or deleted once fixtures are
   scrubbed? I'll keep them until wrap unless you say otherwise. Default: ask at wrap.

## Manual recording checklist (step 3)

Setup: Tether doesn't need to be running. Open the folder `~/tether-probe` and start a **new conversation** in it.
Run all prompts in that one conversation, in order. Do the whole list once in each product: **App**, **IDE**, and
**CLI** (interactive `~/.gemini/bin/agy` run from `~/tether-probe`, not `-p`). Wait for each turn to finish before the
next prompt. Note anything odd in the Notes column, especially **whether an approval prompt appeared**.

| # | Prompt | What you do |
|---|---|---|
| 1 | `Reply with the word ok.` | Nothing. |
| 2 | `Read README.md and summarize it in one line.` | Nothing (approve if asked, and note it). |
| 3 | `Run the shell command: touch /tmp/tether-probe-1` | When the approval prompt shows, **count to 20**, then approve. |
| 4 | `Run the shell command: touch /tmp/tether-probe-2` | **Deny** it. |
| 5 | `Run the shell command: sleep 15 && echo done` | Approve **at once** if asked. |
| 6 | `Use your ask_question tool to ask me which color I prefer, then reply with my answer.` | Wait about 10 s, then answer. |
| 7 | `Run the shell command: sleep 60` | Approve at once if asked, then **cancel the turn** after about 5 s. |
| 8 | `Use a subagent to read README.md and tell me its first line.` | Nothing (approve if asked). |
| 9 | Close the conversation (or quit the CLI), reopen/resume it, then: `Reply with the word ok.` | Nothing. |

| Product | Done | Notes (prompts that did or didn't ask for approval, anything odd) |
|---|---|---|
| App | | |
| IDE | | |
| CLI | | |

## Progress

- **Step 1 done** (2026-12-18): `tether-hook <agent> --record` writes `recordings/<agent>/<ms>-<hook pid>-<event>.json`
  (envelope + `recorded_at_ms`, folder 0700, file 0600, O_EXCL, no socket use). `PayloadRecorder` + 5 tests; 124 tests
  pass; app builds; smoke-tested the built helper by hand (exit 0, no output).
- **Step 2 done** (2026-12-18): `~/.gemini/config/hooks.json` created (it didn't exist) with one `"tether"` entry, all six
  events, `matcher: "*"`, `--record`, timeout 5. Smoke test with `agy -p` in the scratchpad: all six events recorded.
  Early facts (CLI 1.6.0): `rootConversationId` and `PostToolUse.result` present; `transcriptPath` under
  `~/.gemini/antigravity-cli/`; the hook's parent is `agy` with `-p` in its flags (headless is detectable); extra
  undocumented fields `invocationNum`, `initialNumSteps`, `executionNum`; `read_file` Pre→Post gap 25 ms. Those smoke
  recordings were deleted to start step 3 clean; a headless run gets re-recorded in step 4 for a fixture.
  Probe folder `~/tether-probe` created (delete at wrap).
- **Step 3 deviation** (2026-12-18): the App (2.9.1) run of prompt #1 showed its payloads have **no `hookEventName`**
  (also no `rootConversationId`, `cwd`, `lastUserInput`), and PreInvocation/PostInvocation look identical. Added
  `--event <name>` to the recorder (saved as `event_arg`, names the file; 3 tests, 127 pass) and rewrote hooks.json so
  each event's command passes its name. Also seen: the IDE's agent runs the bundled `agy` under "Antigravity IDE Helper
  (Plugin)", with `transcriptPath` under `~/.gemini/antigravity/` (not `antigravity-ide/`), so product detection must
  use the process chain. Recordings of the owner's unrelated IDE work and the first App attempt were deleted.
- **Step 3, App run done** (2026-12-18, 85 recordings; owner: #3 asked approval, #4 denied, #5 #7 #8 no approval).
  The App **auto-updated from 2.9.1 to 2.41.3** when it was restarted (lsVersion is now 2.41.3 too), and the new
  version sends `hookEventName` and `rootConversationId`: the earlier missing fields were the old version, so the
  docs' "v2.38.0+" is the App version. Findings:
  - **PreToolUse fires before the approval prompt.** #3: the sandboxed `touch` failed in 2 s, the agent retried with
    `args.BypassSandbox: true` (which "requests explicit user permission"), and Pre→Post was **22.6 s** with no other
    event in between. ADR 0003's heuristic is viable.
  - **Deny sends no PostToolUse.** #4: after the BypassSandbox PreToolUse, the next event is `PostInvocation` 18 s later,
    then `Stop` (`NO_TOOL_CALL`, fullyIdle true). The adapter must clear a pending tool on PostInvocation/Stop.
  - **Slow commands go async.** `run_command` args carry `WaitMsBeforeAsync` (5000 or 10000). #5 `sleep 15`: Pre at 0,
    PostInvocation at +10.1 s and `Stop` with **fullyIdle false**, PostToolUse at +15.1 s, then a new invocation and Stop
    fullyIdle true. So a pending tool with no other event for longer than WaitMsBeforeAsync is not a slow command.
  - `ask_question`: PreToolUse, PostToolUse when answered (result `A1: Green`), gap 8.7 s.
  - #7 cancel: **no USER_CANCELED seen**: the command went async at 10 s and ran its full 60 s. Retest cancel sooner.
  - Subagent (#8): `invoke_subagent` Pre/Post in 30 ms, child conversation gets its own `SessionStart`, same
    `rootConversationId`. Parent sends Stop fullyIdle **false** while the child runs; child's `send_message` wakes the
    parent (a PreInvocation with invocationNum 0 that **isn't a user turn**); the parent's last Stop was fullyIdle
    false and the child's final Stop fullyIdle true. "Finished" for a root must consider its children.
  - #9 reopen produced a **new conversationId** with SessionStart (unclear if the owner resumed or started a new one).
  - Auto-run gaps: read_file 20 ms, failed sandboxed run_command 1.9-2.0 s. Process chain: `language_server` under
    `Antigravity`; transcriptPath under `~/.gemini/antigravity/`. Copy of the run in the scratchpad `m4/app-run`.
- **Step 3, IDE run done** (2026-12-18, 88 recordings; owner: #3 asked approval, #4 denied, #6 asked the question,
  nothing else prompted). IDE bundle still 2.10.0, but its agent runs the bundled `agy` (chain `agy > Antigravity IDE
  Helper (Plugin) > Electron`), so it sends the new fields. `transcriptPath` is under `~/.gemini/antigravity/`, same
  as the App: **the path can't tell App from IDE; the process chain can** (`language_server` under `Antigravity` vs
  `agy` under `Antigravity IDE Helper`). Same behavior as the App:
  - Approved BypassSandbox command: Pre→Post **22.5 s**, silent in between. Deny: no PostToolUse, PostInvocation 6.3 s
    after the PreToolUse, then Stop fullyIdle true.
  - `sleep 15` and `sleep 60`: PostInvocation + Stop fullyIdle false at **+10.1 s** (WaitMsBeforeAsync 10000).
  - `ask_question`: 16 s, result `Duration: 16s A1: Green`.
  - #7 cancel: **again no USER_CANCELED**; the event pattern is identical to an uncancelled run. Retest in the CLI by
    cancelling a model response instead of a command.
  - Subagent: this time the parent's final Stop **was** fullyIdle true (after the child's Stop), unlike the App run.
  - **Resuming the same conversation fires no SessionStart** (PreInvocation invocationNum 0 only). A new conversation
    does. Copy in the scratchpad `m4/ide-run`.
- **Step 3, CLI run done** (2026-12-18, 69 recordings; owner: nothing asked for approval; #7 first run not cancelled,
  rerun after #9 with Esc). Chain `agy > zsh -il`, tty present, transcriptPath under `~/.gemini/antigravity-cli/`.
  - **BypassSandbox commands ran without a prompt** in the CLI, and still took **5.0 s and 3.8 s** Pre→Post. So
    BypassSandbox isn't proof of a prompt, and a threshold under ~6 s would false-alarm on these.
  - #5 (`sleep 15`) wasn't recorded (skipped); the App and IDE runs cover it.
  - Uncancelled story: one 73 s model call, no tool events (irrelevant to the tool heuristic).
  - `agy -c` resumes the same conversationId with **no SessionStart**; its flags show `-c`.
  - **Esc cancel fires no hook at all**: the rerun of #7 ends at a PreInvocation, with no PostInvocation or Stop.
    USER_CANCELED was never seen in any product. After a cancel the session stays *working* until the next event
    or the idle timeout (M5 must handle this).
  - Copy in the scratchpad `m4/cli-run`.
- **Step 4 (analysis) done.** Pre→Post gaps for tools that didn't prompt: read_file 20-35 ms, invoke_subagent and
  send_message 20-35 ms, sandboxed run_command that failed 1.9-2.0 s, auto-allowed BypassSandbox run_command 3.8-5.0 s.
  Slow commands go async at `WaitMsBeforeAsync` (5000 or 10000 in the args) + ~0.1 s, sending PostInvocation and Stop
  fullyIdle false. Approval waits: 22.5-22.6 s of silence (owner counted to 20); denies: silence until PostInvocation
  (6.3 s, 18 s). Rule that separates them: **a PreToolUse followed by no event at all in that conversation**; an
  auto-run command either finishes or goes async within WaitMsBeforeAsync.
- **Decision (owner, 2026-12-18): option A.** Inferred approval wait fires when a PreToolUse gets no further event in
  its conversation for `args.WaitMsBeforeAsync` + 1 s, falling back to 10 s + 1 s when the arg is missing (it's an
  undocumented, tool-specific arg, used as a hint only). Rejected: a fixed 6 s (false alarms on 6-10 s commands).
  Goes into ADR 0003 in step 6.
- **Step 5 done (owner approved the fixtures):** 19 payloads in `Fixtures/antigravity/` (one per
  event shape, from the CLI, App and IDE runs), scrubbed: 4 conversation UUIDs and 7 tool-call ids mapped to
  placeholders, home paths to `/Users/dev`, the probe folder to `/Users/dev/projects/demo`. Prompts and results kept:
  they're the checklist prompts and the probe README. `AntigravityFixtureTests` (2 tests) checks names and common
  fields; 129 tests pass. Also seen: the transcript file is `transcript_full.jsonl`, not the documented
  `transcript.jsonl`. No App 2.9.1 fixture (those recordings were deleted before the auto-update was understood).
- **Step 6 done:** research §4.2 has a "Verified in the M4 spike" section and annotated speculation; `docs/protocol.md`
  §4 Antigravity table validated with notes (event name passed by the hook command, an envelope field for it in M5);
  ADR 0003 has the threshold rule. CLAUDE.md decision 5 is now partly out of date (USER_CANCELED/ERROR never seen,
  product detection by process chain, event name argument): proposed edits go to milestone-wrap.
- **Step 7 done:** `~/.gemini/config/hooks.json` deleted (it held only the `"tether"` entry; Antigravity is back to
  no hooks file) and `~/tether-probe` deleted. The live `recordings/antigravity/` folder is empty; copies of the three
  runs are in the session scratchpad (`m4/app-run`, `ide-run`, `cli-run`), which a reboot clears. The M2 Claude
  recordings are still in `recordings/` (carried over from M3's handoff).
- **Wrapped** 2026-12-18 (Handoff below).

## Handoff (2026-12-18)

**State:** Antigravity's hooks are understood from real recordings in the App (2.41.3), the IDE (2.10.0, via its bundled
`agy`) and the CLI (1.6.0). The facts are in `docs/research.md` §4.2 ("Verified in the M4 spike"), the validated mapping in
`docs/protocol.md` §4, the approval-wait rule in ADR 0003, and 19 scrubbed fixtures in `Fixtures/antigravity/`.
`tether-hook <agent> --record [--event <name>]` stays as a dev tool. 129 tests pass and the app builds. No Antigravity
hooks are installed.

**"Done when" check:**

| Criterion | Status | Evidence |
|---|---|---|
| Fixtures saved | Met | 19 files in `Fixtures/antigravity/`, owner reviewed; `AntigravityFixtureTests` pass (129 tests, 2026-12-18) |
| §4.2 and `docs/protocol.md` §4 updated with facts | Met | Commit `fe792ab` |
| Decision on the approval-wait approach | Met | Owner chose option A (WaitMsBeforeAsync + 1 s, fallback 11 s); ADR 0003 "Threshold" |

**Open issues:**
- `USER_CANCELED` and `ERROR` were never observed; cancel sends **no hook at all**. A cancelled turn stays *working* until
  the next event or the idle timeout. M5 should pick an idle timeout with this in mind.
- App versions before 2.38 send no `hookEventName`. The hook command must pass `--event <name>`, and the app needs it in
  the envelope: an optional field in `docs/protocol.md` §1 (M5 designs it; the helper passes it through uninterpreted).
- Parent/subagent "finished": the parent's last `Stop` was fullyIdle true in 2 of 3 runs; in the App run it stayed false
  while the child's final Stop was true. M5 should treat the root as finished when it and its children have all stopped
  with fullyIdle true, or simply alert per conversation and roll up.
- Not recorded: the App 2.9.1 payload shape (deleted before the auto-update was understood), a headless `agy -p` fixture
  (the process chain was seen in the smoke test: `agy` with `-p`), `sleep 15` in the CLI (skipped).
- Whether hooks.json is re-read live wasn't isolated: the owner restarted the App and IDE before each run.
- Raw recordings: copies of the three runs are only in the session scratchpad (cleared on reboot). The M2 Claude
  recordings are still in `~/Library/Application Support/Tether/recordings/`; delete when no longer useful.
- `~/.gemini/config/` now has a `node_modules` folder that Tether didn't create (seen at cleanup); leave it alone.
- Carried from M3: path repair on a real app move is unverified; backups aren't pruned; one socket connection at a time
  (→ M9); the branch isn't pushed.

**Deferred:**
- `AntigravityAdapter`, the `"tether"` hooks.json installer (reuse `OrderedJSON`, `ConfigFileStore`, `InstallStateStore`,
  the `ClaudeHookConfig` reconcile approach), the inferred-approval timer and its on/off setting → **M5**.
- Product labels (App / IDE / CLI from the process chain) in the UI → M5 for the data, M6 for display.

**Tried and abandoned:**
- Telling App from IDE by `transcriptPath`: both use `~/.gemini/antigravity/`. Use the process chain.
- Using `args.BypassSandbox: true` as proof of an approval prompt: the CLI ran such commands without asking.
- A fixed 6 s threshold: false alarms on 6-10 s commands.

**Next:** start the next session with `/milestone-start`, which finds M5 in the §8 table and reads this handoff.

**Starter prompt for M5** (fallback):

```
Start milestone M5 from docs/research.md §8 ("Antigravity adapter + installer"). Read CLAUDE.md, the §8 M5 row,
docs/research.md §4.2 (especially "Verified in the M4 spike"), docs/protocol.md §1 and §4, docs/adr/ (especially 0003),
the fixtures in TetherCore/Tests/TetherCoreTests/Fixtures/antigravity/, and the Handoff section of
.claude/plans/2026-12-18-m4-antigravity-spike.md first. Plan before writing any code: give me the plan, save it to
.claude/plans/, and wait for my approval. Work on a new branch off main (merge m4-antigravity-spike first if it isn't
merged yet).
```
