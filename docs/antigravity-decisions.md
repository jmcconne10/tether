# Antigravity decisions register

Every Tether behavior that exists because of how Antigravity works today. Antigravity's hooks are young and change
between versions (the App went from 2.9.1 to 2.41.3 during M4 and gained fields). When it updates, walk this list:
each entry says what we assumed, why we chose what we did, how to re-check it, and what to change if it no longer holds.

**Versions behind these entries:** App 2.41.3, IDE 2.10.0 (its agent runs the bundled `agy`), CLI 1.6.0, recorded
2026-12-18 in M4 ([plan](../.claude/plans/2026-12-18-m4-antigravity-spike.md)). The raw facts are in
[research §4.2](research.md#42-google-antigravity) ("Verified in the M4 spike"), the mapping in
[protocol §4](protocol.md#4-adapter-mappings).

**How to re-check after an update:** point a hook at `tether-hook antigravity --record --event <name>` (see `CLAUDE.md`,
Commands), run the M4 checklist (plain answer, `read_file`, a prompted command approved after ~20 s, one denied,
`sleep 15`, `ask_question`, cancel, subagent, second turn, resume), and compare against the "Assumes" lines below. Add
new fixtures for any payload whose shape changed.

**Decision types:**
- **Workaround:** Antigravity lacks a signal, so Tether makes do without it.
- **Heuristic:** Tether guesses, and labels the guess.
- **Compatibility:** keeps older Antigravity versions working.
- **Detection:** how Tether tells products, modes or installs apart.
- **Mapping:** how a reported hook becomes a Tether state.
- **Safety:** protects the user's config and hooks.
- **Scope:** something Tether deliberately doesn't do.

Status: *planned* = in the M5 plan, not built yet; *built* = in the code, with the file named.

---

## Hooks and config

### A1. Each hook command passes `--event <name>` (Compatibility)
- **Assumes:** App versions before 2.38 send no `hookEventName`, and their PreInvocation and PostInvocation payloads look
  identical, so only the command can say which event ran.
- **Reason:** works on old and new versions with one hook format; the adapter prefers the payload's name when present.
- **Re-check:** do all versions users still run send `hookEventName`?
- **If it changes:** the argument can stay (harmless) or be dropped from the installer.
- **Status:** built (helper and envelope `hook_event`, M5 step 1); adapter fallback built in `AntigravityAdapter`.

### A2. One top-level `"tether"` entry in the global `~/.gemini/config/hooks.json` (Safety, Scope)
- **Assumes:** the App, IDE and CLI all read this one global file; a named top-level entry with `matcher: "*"` on tool
  events works in all three.
- **Reason:** install and uninstall touch only our entry; workspace files (`.agents/hooks.json`) belong to projects.
- **Re-check:** a hook in the global file still fires in each product; the schema (entry → events) is unchanged.
- **If it changes:** update `AntigravityHookConfig` and its validator.
- **Status:** built (`AntigravityHookConfig`, `AntigravityHookFormat` + `HookInstaller`).

### A3. Strict validation before and after writing hooks.json (Safety)
- **Assumes:** a malformed hooks.json is rejected **entirely**, silently disabling every hook the user has.
- **Reason:** a mistake on our side would break the user's other hooks, and writing into a file Antigravity already
  rejects would leave our hooks silently dead.
- **Re-check:** the documented schema (handler fields, which events take matcher groups) and whether new keys appeared.
- **If it changes:** update the validator; unknown keys are already allowed so new fields don't cause refusals.
- **Status:** built (`AntigravityHookConfig.validate`, run on the existing document and on the result). A matcher group without `matcher` is accepted (not documented either way).

### A4. No `PostInvocation` hook (Scope)
- **Assumes:** PostInvocation adds nothing Tether needs: a PreInvocation or Stop follows it within ~30 ms (M4 timelines).
- **Reason:** it fires after every model call, so skipping it saves a helper launch per call.
- **Re-check:** if a future version puts something useful on PostInvocation (e.g. an error), add it back.
- **Status:** built (`AntigravityHookConfig.events`).

### A5. Detected by `~/.gemini/antigravity`, `antigravity-ide` or `antigravity-cli` (Detection)
- **Assumes:** these folders exist once a product has run; `~/.gemini` alone is shared with Gemini CLI.
- **Reason:** avoid installing hooks for someone who only has Gemini CLI.
- **Re-check:** folder names after an update or rename.
- **Status:** built (`AntigravityHookFormat.isDetected`).

### A6. Tether's hooks print nothing, including on `PreToolUse` (Compatibility)
- **Assumes:** a hook that prints nothing and exits 0 lets the tool run. Seen in M4 with no visible effect.
- **Reason:** the helper is a dumb pipe, and saying nothing was the simplest way to fail open.
- **Doubt (2026-12-21):** CodeIsland's `AntigravityHookContract.swift` says empty output, `{}`, a non-zero exit or a timeout
  all refuse the call. It and Open Island always print `{"decision":"allow"}`, which defers to Antigravity's own
  permissions. This contradicts what M4 saw.
- **Result (2026-12-22):** the claim doesn't hold on current versions. App 2.41.3 and IDE 2.10.0, Tether running plus a
  second silent `PreToolUse` hook: `read_file` and a sandboxed `curl` ran, and `curl` outside the sandbox showed the normal
  approval prompt, then ran. `agy` 1.6.1 with `-p` (2026-12-21): the tool ran with Tether running, with Tether quit, with the
  helper missing (the guard), and when a hook exited 1 or timed out. A hook printing `{"decision":"deny"}` did block it.
  Not tested: interactive `agy`; Tether quit or its helper missing in the App and IDE; older versions. Sandboxed commands
  run without a prompt, so a re-check needs one that runs outside the sandbox.
- **Re-check:** in the App, IDE and `agy` (interactive and `-p`), run a tool with Tether running, quit, and deleted (the
  `|| exit 0` guard is silent too). Does it run, and does the normal approval prompt still appear?
- **If it changes:** Tether would be blocking tools, so print `{"decision":"allow"}` for `PreToolUse` on every path,
  including the guard in the installed hook command, and repair existing installs.
- **Status:** built (`HookHelper`); re-checked 2026-12-22, no change needed.

## Mapping hooks to states

### B1. Every `PreInvocation` means *working* (Workaround)
- **Assumes:** there's no "user submitted a prompt" hook; every model call sends PreInvocation (`invocationNum`,
  undocumented, is 0 on the first call of a turn). When a command goes async at `WaitMsBeforeAsync`, the next model
  call's PreInvocation is the **first** event (+0.1 s); `Stop` comes 1.7-3.5 s later.
- **Reason:** it's the only "turn began" signal, and later calls must count too, or every slow command would raise a
  false approval guess (C2). Found in M5 from the M4 App and IDE timelines; the M5 plan first said to ignore later calls.
- **Re-check:** a slow command (`sleep 15`) still sends PreInvocation before the guess would fire (about 1 s of margin).
  If Antigravity adds a prompt-submit hook, use it for turn starts.
- **Status:** built (`AntigravityAdapter`).

### B2. Any event can create a session (Workaround)
- **Assumes:** resuming a conversation (IDE history, `agy -c`) sends no `SessionStart`.
- **Reason:** otherwise resumed conversations would be invisible.
- **Re-check:** whether resume now sends SessionStart (harmless either way).
- **Status:** built (`Session(first:)`, shared with Claude).

### B3. `ask_question` → *needs input*, reported (Mapping)
- **Assumes:** asking the user arrives as `PreToolUse` with `toolCall.name == "ask_question"`; its PostToolUse comes
  when the user answers.
- **Re-check:** the tool name.
- **Status:** built (`AntigravityAdapter`).

### B4. `Stop` with `fullyIdle: false` → still *working*, no alert (Mapping)
- **Assumes:** `fullyIdle: false` means work continues in the background (an async command, a running subagent), and a
  later Stop with `fullyIdle: true` follows. `fullyIdle` missing is treated as true.
- **Re-check:** both values still sent; the later `true` Stop still arrives.
- **Status:** built (`AntigravityAdapter`).

### B5. `USER_CANCELED` → interrupted, `ERROR` → failed (Mapping, unverified)
- **Assumes:** what the docs say; **never observed** in M4.
- **Re-check:** cancel a turn and force an error; see whether these finally appear.
- **If they appear:** the stale-working timeout (D2) matters less.
- **Status:** built (`AntigravityAdapter`), untested against a real payload.

### B6. A subagent rolls up into its root conversation (Workaround)
- **Assumes:** a child conversation has its own SessionStart and Stop, with the parent's id in `rootConversationId`. The
  parent's Stop is `fullyIdle: false` while the child runs, and its **last** Stop was `fullyIdle: true` in only 2 of 3
  M4 runs (the App run stayed false).
- **Reason:** one row per thing the user started; no early *finished* when only the child is done. If the root is
  working only because of a `fullyIdle: false` Stop and every child has stopped with `fullyIdle: true`, the row
  shows *finished*.
- **Re-check:** the parent's final Stop in the App; whether children still get separate conversation ids.
- **If the parent reliably ends with `fullyIdle: true`:** drop the exception.
- **Status:** built (`SessionStore.rows`, `finishRootIfSubagentsDone`, `markSeen`); checked against the M4 App and CLI orderings.

## Approval waits

### C1. "Probably waiting for approval" is inferred, on by default (Heuristic)
- **Assumes:** **no hook fires when Antigravity waits for approval.** PreToolUse fires *before* the prompt, and nothing
  else arrives from that conversation until the user acts.
- **Reason:** an alert that's sometimes wrong, and says so, beats missing every approval wait. Decided in
  [ADR 0003](adr/0003-infer-antigravity-approval-waits.md) and research §9 decision 3; a setting turns it off.
- **Re-check:** does a newer version add a permission or notification hook? **If it does, replace the guess with a
  reported signal** and keep the guess only for older versions.
- **Status:** built (`SessionStore.fireDueApprovalWaits`, `inferApprovalWaits`, `Session.attentionIsInferred`; app: `AppDelegate.scheduleApprovalCheck`, menu toggle saved in UserDefaults `inferApprovalWaits`, row text "Probably waiting for approval").

### C2. Threshold = `toolCall.args.WaitMsBeforeAsync` + 1 s, fallback 11 s (Heuristic)
- **Assumes:** a command that runs without a prompt either finishes within `WaitMsBeforeAsync` (undocumented; 5000 or
  10000 seen) or goes async at that point, calling the model again (PostInvocation + PreInvocation at +0.1 s; `Stop` only
  1.7-3.5 s later). So silence past it means a prompt, **as long as PreInvocation counts as an event** (B1).
- **Reason:** a fixed 6 s threshold false-alarmed on 6-10 s commands; owner chose this rule (ADR 0003, option A).
- **Re-check:** the arg still exists; slow commands still go async at it.
- **Status:** hint built (`AntigravityAdapter.approvalGuessDelayMs`; values outside 0-10 min use the fallback); timer built (`SessionStore`; deadline measured from when the app receives the event).

### C3. A deny is cleared by any later event (Workaround)
- **Assumes:** a deny sends **no PostToolUse**; the next events are PostInvocation, then Stop.
- **Reason:** after a deny the agent calls the model again (PreInvocation) and then stops, so the guess clears at once.
- **Re-check:** what follows a deny.
- **Status:** built (`SessionStore.apply` clears the pending tool on any event in the session).

### C4. A cancel during an approval prompt leaves the guess showing (Workaround, known limit)
- **Assumes:** cancelling sends no hook (B5), so a cancelled approval prompt looks exactly like one still waiting: a
  PreToolUse followed by silence. Seen in the M5 manual check (IDE, 2026-12-18): the guess appeared about 10 s after the
  cancel.
- **How it behaves:** the row keeps *probably waiting for approval* until the next event in that conversation (any new
  prompt there clears it) or the 1-hour cleanup (D1). The 10-minute stale timeout (D2) only covers *working*, and clicking
  the row only clears *finished*. Meanwhile the hand icon outranks every other state in the menu bar.
  Since M7 the guess also makes one soft sound (and a notification, if those are on) when it appears.
- **Reason:** owner decided (2026-12-18) to document it instead of adding code: it's rare and clears itself on the next
  prompt. A timeout was rejected because a real approval wait should still show when the user comes back from a break.
- **If it becomes a nuisance:** let clicking a row clear a *guessed* wait (`Session.markedSeen`), leaving reported states
  alone. If Antigravity starts sending `USER_CANCELED` on cancel, it clears itself (B5).
- **Status:** documented; no code.

## Session cleanup

### D1. A live agent process doesn't keep an Antigravity session forever (Workaround)
- **Assumes:** no session-end hook exists, and the App's agent process (`language_server`) outlives every conversation.
- **Reason:** "PID alive → keep" (the Claude rule) would keep App sessions indefinitely, so the 1-hour idle timeout
  applies anyway. A dead PID still removes the session.
- **Re-check:** a session-end hook appears, or the App runs one process per conversation.
- **Status:** built (`CleanupPolicy.antigravity`, `SessionStore.sweep`).

### D2. *Working* with no event for 10 minutes → *idle* (Workaround)
- **Assumes:** **cancelling sends no hook at all** (stop button, Esc), so a cancelled turn would stay *working*.
- **Reason:** owner decided 10 minutes (2026-12-18). Cost: a command running silently for over 10 minutes shows
  *idle*; any later event (finish, question, approval) still updates it at once.
- **Re-check:** does cancel now send a Stop (`USER_CANCELED`)? If so, this timeout can go.
- **Status:** built (`CleanupPolicy.antigravity.staleWorkingAfter`).

## Products and modes

### E1. App, IDE or CLI comes from the process chain (Detection)
- **Assumes:** the hook's ancestors are `language_server` < `Antigravity` (App), `agy` < `Antigravity IDE Helper
  (Plugin)` (IDE), `agy` < a shell (CLI). `transcriptPath` is under `~/.gemini/antigravity/` for **both** App and IDE, so
  it can't tell them apart.
- **Re-check:** process names after an update (Electron helper names change easily).
- **If it changes:** update the names in `AntigravityAdapter`; unknown chains just leave `product` out.
- **Status:** built (`AntigravityAdapter.product`).

### E2. Headless = `agy` with `-p`, `--print` or `--prompt` (Detection)
- **Assumes:** `agy -p` runs hooks too, with the flag visible on the `agy` process.
- **Reason:** never alert on a run nobody is watching (CLAUDE.md decision 2).
- **Re-check:** flag names in `agy --help`.
- **Status:** built (`AntigravityAdapter`).

### E3. Jumping lands on the IDE's project window, but only on the App itself (Scope)
- **Assumes:** opening a folder in the running IDE focuses the window that already has it, and `workspacePaths` in the
  payload is that folder. The App has no documented way to open a conversation (`antigravity://` routes are undocumented).
- **Reason:** F1 rules out undocumented routes. With several workspace paths, or an `agy` started in the IDE's terminal
  outside a repository root, Tether only brings the IDE forward, because opening the wrong folder opens a new window.
- **Re-check:** two IDE windows, click the session of the one behind; look for documented URL routes.
- **If routes get documented:** open the conversation by `conversationId`.
- **Status:** built (`JumpPlanner`, `JumpController`); checked by hand 2026-12-19 in the App, the IDE and `agy` in Terminal.

## Policy

### F1. No undocumented internals (Scope)
- The language-server port and CSRF token in `~/.gemini/antigravity/daemon/hub_*.json`, `conversation_summaries.db` and
  the transcript format are off limits except for clearly labeled experiments. They'd give better signals (real
  approval state) but break without notice. Revisit only if Antigravity documents an API.
