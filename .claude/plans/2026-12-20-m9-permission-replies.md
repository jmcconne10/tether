# M9: Approve or deny Claude permissions from the notch

Branch: `m9-permission-replies` (off `main` at `3610e7d`; M8 is already merged and pushed).

**Status: in progress.** Approved 2026-12-20.

## Goal

When Claude Code asks for permission, the notch shows exactly what it wants to run, with **Allow once**, **Always** and
**Deny**. Ignoring it costs nothing: Claude's own prompt still works.

**Done when** (from `docs/research.md` §8, made checkable):
1. Allow once in the notch runs the tool, with nothing typed in the terminal.
2. Deny stops the tool, and Claude is told the user denied it.
3. Always runs the tool and saves the rule shown on the button, so the same request doesn't ask again.
4. Ignoring the notch leaves the normal prompt working. Answering there removes the buttons from the notch.
5. Quitting or killing Tether while a request is open leaves the normal prompt working, with no error in Claude.
6. Two requests open at once (two sessions) each get their own answer, never the other's.
7. `claude -p` runs, `AskUserQuestion` and plan approvals are never held by Tether.
8. The buttons always show the whole request, and a click meant for something else can't approve one.
9. Logic tests pass (`swift test --package-path TetherCore`), and the app builds.

## Out of scope

- Antigravity approvals: no hook fires for them (§8 "Later", opt-in experiment).
- Answering `AskUserQuestion` or approving a plan (`ExitPlanMode`) from the notch. Both still alert, and a click jumps to them.
- Editing the command before allowing it, typing a reason for a denial, and keyboard shortcuts.
- Allow and Deny on macOS notifications (an M7 deferral). Their text never includes the command, so it would mean
  approving blind.
- Buttons in the menu bar menu, which can't show a long command properly.

## Key decisions

1. **The open connection is the request.** The helper sends the envelope, closes only its sending side and waits for a
   reply. The app keeps that connection under a new request ID and writes the answer to it. Nothing is matched by tool or
   session, because `PermissionRequest` has no `tool_use_id`.
2. **Only the `PermissionRequest` hook waits,** because its command gets a new `--wait` argument and a longer timeout.
   Every other hook stays send-and-exit with 5 s. The app closes the connection at once for anything it won't answer,
   so the rules about what to hold live in the app (CLAUDE.md decision 1).
   - The launch repair updates hooks that are already installed. It does so without a notice, as path repairs do now.
   - An old hook without `--wait` keeps working as an alert, without buttons.
3. **Three timeouts in order:** the app gives up first, then the helper, then Claude's hook timeout. Starting values are
   580, 590 and 600 s; step 1 confirms or changes them. Every one of them ends in no output, so Claude's prompt decides.
   The listener also drops a request the app's main thread hasn't picked up within 2 s, so a hung Tether can't hold one.
4. **"Always" only ever means a permission rule Claude suggested.** Claude sends `permission_suggestions`, which can
   contain rules (`addRules`), but also a mode change or extra folders. Our recorded `touch` request suggested *only*
   `setMode: acceptEdits` and `addDirectories`, which allow far more than the one command. So:
   - Always appears only if there's an `addRules` suggestion with `behavior: allow`, and it names the rule and where it's
     saved, e.g. "Always allow `Bash(npm test)` in this project".
   - Tether returns just those entries, unchanged, in `updatedPermissions`. Claude Code writes its own settings file.
   - Otherwise only Allow once and Deny are shown. The other choices remain in the terminal.
5. **Deny doesn't interrupt the turn.** Claude gets the message "The user denied this in Tether." and may try another way.
   The terminal's own "No" can behave differently; step 1 records how.
6. **The whole request is visible before it can be allowed.** The command, or the file path or tool input, scrolls if it's
   long and is never cut off. Control and invisible characters are shown as escapes, so text can't hide. If Tether can't
   show a request in full, it offers no Allow, only the jump.
7. **Stray clicks can't approve.** Buttons do nothing for the first 0.5 s after they appear or move, because the list opens
   under the pointer and the next request can slide into place. Clicks in the request area don't jump; the row above does.
8. **A request ends when its connection does.** That covers an answer in the notch, a timeout and a killed hook. The session
   ending, a new prompt, `Stop` and `Interrupt` also end it. While one is open, an event from another tool running in
   parallel doesn't clear *needs permission*. After the last answer the session shows *working* at once, because the next
   hook only comes when the tool ends.
9. **A setting, "Approve from Notch", on by default.** When it or "Show in Notch" is off, nothing is held and M8's behavior
   remains.
10. **Request contents stay in memory and in the notch.** They're never logged, saved or put in a notification.

## Files

TetherCore (test-first with the `tdd` skill), new folder `Permissions/`:
- `Permissions/PermissionRequest.swift` (what to show, the options, the suggested rules),
  `Permissions/PendingRequests.swift` (which requests are open, answer, expire).
- `Protocol/TetherEvent.swift`: `request`. `Adapters/ClaudeCodeAdapter.swift`: build requests, render decisions.
  `Adapters/AgentAdapter.swift`: the decision-rendering requirement (Antigravity renders nothing).
- `SocketListener.swift`: hand a connection over for a later reply, notice when it closes.
- `Hook/HookHelper.swift`, `Hook/UnixSocketSender.swift`, `Hook/ProcessInspector.swift` (sender protocol): `--wait`, read
  the reply. `tether-hook/main.swift`: print it.
- `Install/ClaudeHookConfig.swift`: per-event arguments and timeout.
- `Sessions/SessionStore.swift`, `Sessions/Session.swift`: decision 8.

App (`Tether/Tether/`, checked by hand):
- `Notch/PermissionCard.swift` (new), `Notch/NotchView.swift`, `Notch/NotchController.swift` (taller window, sizes).
- `AppDelegate.swift` (wiring), `TetherApp.swift` (the setting).

Docs: `docs/protocol.md` §2 to §4, `docs/research.md` §3.4 and §4.1 (what step 1 finds), `README.md`, and an ADR on what
Tether will and won't answer (decisions 4 to 6).

## Steps

1. **Measure what Claude Code does while this hook waits.** The docs don't say. Use a throwaway hook outside the repo,
   loaded with `claude --settings` so the real settings aren't touched:
   - Is the terminal prompt shown while the hook is still running, or only afterwards?
   - If the user answers there first, is the hook killed? Can the app see its connection close?
   - What happens on timeout, on a denial, and to a rule returned in `updatedPermissions`? What do suggestions look like for
     an ordinary command, a file edit and an MCP tool? Save scrubbed fixtures.
   - **If the prompt is hidden while the hook waits, stop and ask the owner.** Ten minutes would then be far too long, and
     the choice is between a short wait and making the feature opt-in.
2. **Allow once, end to end (TDD):** helper `--wait`, held connection, adapter request and reply, installer change, and a
   plain card in the notch.
3. **Deny, Always and the safety rules (TDD):** decisions 4 to 7.
4. **Lifetime (TDD):** decision 8, the timeouts, several requests at once, app quit, and the setting.
5. **Notch layout:** long commands, several cards, small pill displays.
6. **Manual verification (you)** with the checklist below.
7. **Docs and Progress**, then stop for `/milestone-wrap`.

### Manual verification (step 6)

Use sessions in `default` permission mode: `auto` rarely prompts.

| # | Check | Result |
|---|---|---|
| 1 | Allow once from the notch: the tool runs, the row shows *working* | Pass (2026-12-20, reported by the owner, in Terminal) |
| 2 | Deny: the tool doesn't run, Claude says it was denied | Pass (2026-12-20, reported by the owner, in Terminal) |
| 3 | Always: the rule on the button is saved, and the same request doesn't ask again | Pass (2026-12-20, reported by the owner, in Terminal) |
| 4 | Ignore the notch, answer in the terminal: works, and the buttons disappear | Pass (2026-12-20, reported by the owner, in Terminal) |
| 5 | Quit Tether with a request open: the terminal prompt works, no error | Pass (2026-12-20, scripted real session: the helper left within 0.2 s of the quit, then "Yes" in the terminal ran the tool) |
| 6 | Two sessions asking at once: each answer reaches the right one | Pass (2026-12-20, reported by the owner, in Terminal) |
| 7 | A question and a plan approval: no buttons, the row still alerts and jumps | Pass, both (2026-12-20, reported by the owner, in Terminal) |
| 8 | A long, multi-line command: readable in full | |
| 9 | Open the list by hovering and click at once where Allow appears: nothing is approved | |
| 10 | The same from a Claude session in VS Code | |
| 11 | "Approve from Notch" off: alert only, the normal prompt works | |

## From the M8 handoff

- The helper doesn't read replies; no `tool_use_id`: decisions 1 and 2.
- The panel can't take typing (`canBecomeKey` is false): fine, since nothing here needs typing.
- A row click jumps and closes the list, so buttons must not trigger it: decision 7.
- No Allow or Deny for `AskUserQuestion`: criterion 7.
- Skipped: the notification permission prompt on a clean Mac (M10), iTerm2 and tmux (Later), the background-command
  finish and editor windows (unrelated to permissions).

## Open questions

None before starting. Step 1 can raise one (the hidden prompt).

## Progress

- 2026-12-20: branch created, plan written. 229 logic tests pass before any change. Hooks docs re-read: a hook can't override
  a deny rule, and they don't say whether the prompt is shown while the hook runs.
- Step 1 done (2026-12-20, Claude Code 2.1.353, throwaway hook, `default` mode, real interactive sessions). The prompt is
  visible **while** the hook waits, so the long timeouts stay. Facts in `docs/research.md` §3.4. Not measured: suggestions for an
  MCP tool. **Changes to the plan:**
  - Decision 8: a "Yes" in the terminal leaves the hook running (Esc kills it). So a request also ends when a
    `PostToolUse` with the same tool and the same input arrives. Until then the buttons can stay while a slow command runs;
    pressing one does nothing, because Claude ignores late answers.
  - Decision 1: the helper ends its message with a NUL byte instead of closing its sending side. The app can then see the
    connection close. A message ended by EOF (older hooks, `nc`) can't be answered.
  - Decision 3: the app gives up at 570 s, checked by the existing 15 s cleanup, so it needs no extra timer.
- Steps 2 to 5 written test-first: 257 logic tests pass, the app builds. Added to decision 6: Allow and Always stay disabled
  until the whole request has been on screen. The notch window is 480 pt tall (was 300) and its list scrolls.
- Checked with the real app and scripted Claude sessions: the launch repair changed only the `PermissionRequest` entry
  (`--wait`, 600 s); "Yes" in the terminal released the helper as the tool finished; quitting Tether released it at once.
- Docs written: protocol §1 to §4, research §3.4, ADR 0006, README.
- Step 6 in progress: checks 1 to 4, 6 and 7 (owner) and 5 (scripted) pass.
- **Next:** manual checks 8 to 11. Start test sessions with `claude --permission-mode default`. Then step 7 and `/milestone-wrap`.
