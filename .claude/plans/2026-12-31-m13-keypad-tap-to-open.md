# M13: Tap to open from the desk keypad

Branch: `m13-keypad-tap-to-open` (off `main`).

**Approved:** 2026-12-31

This is M5 ("Tap to open") in `~/Code/tether-keypad/MILESTONES.md`, requested by the owner on 2026-12-31 while other
Tether development is paused. It doesn't resume M11.

## Goal

Tapping a key on the desk keypad opens that session, just as clicking its row in the notch does.

**Done when:**
1. A tap brings the right session forward: the exact tab in Terminal and pane in iTerm2, the right window in VS Code and the
   Antigravity IDE, and the app itself in the Antigravity App.
2. A tap on a finished session also clears its alert, in the notch and on the keypad.
3. A tap on a session that has ended does nothing.
4. A tap made before the board has said `hello` on this connection, or after the setting is turned off, does nothing.
5. Logic tests pass and the app builds.

## Out of scope

- Firmware changes. The board already sends `open` and flashes the key.
- Allow or deny from the keypad, shortcuts, and waking or unlocking the Mac.
- A release. The owner decides when this ships.

## What we know

Read in both repos on 2026-12-31:
- A tap sends `{"v":1,"type":"open","id":"<session key>"}`. `KeypadConversation.receive` already returns it as
  `.open(id:)`, and `KeypadLink.talk` ignores it.
- `JumpController.jump(to:)` is the shared code. The notch, the menu and a clicked notification all call it. It marks the
  session as seen, then brings it forward.
- `AlertController.start` already turns an id back into a session, and does nothing if it's gone.
- The board clears its keys when it shows "Disconnected", so nothing can be tapped then. For up to 15 s after Tether stops
  listening the keys still show, though, and a tap from that time might be delivered when the port is next opened.

Not known: **whether macOS lets Tether bring an app forward after a tap.** Every jump so far followed a real click, and macOS can
refuse an app that the user hasn't just interacted with. It can't see a USB tap. Step 2 finds out.

## Key decisions

1. **A tap calls `JumpController.jump(to:)`,** with no keypad version of it. So it also counts as the user's own click: the
   first tap on a Terminal or iTerm2 session may show macOS's Automation prompt.
2. **An `open` that arrives before `hello` is dropped,** in `KeypadConversation`. That covers a leftover tap from before a
   reconnect, and a device that isn't the keypad.
3. **The id lookup moves into `SessionStore`,** shared with notifications, so "an ended session does nothing" has a unit test.
4. **`KeypadLink` reports taps through a callback,** like its status. `KeypadController` passes them to the main thread and
   drops any from a link that has been stopped.
5. **The notch list isn't touched.** A click in the notch closes the list because the pointer is on it. After a tap, the list
   closes as usual when the pointer leaves.
6. **Taps are logged without the id or project name.**

## Files

- TetherCore: `Keypad/KeypadConversation.swift` (decision 2), `Keypad/KeypadLink.swift` (decision 4),
  `Sessions/SessionStore.swift` (decision 3), and their tests.
- App: `Keypad/KeypadController.swift` (takes the jumper, handles taps), `AppDelegate.swift` (passes it in),
  `Alerts/AlertController.swift` (uses the shared lookup).
- Docs: `docs/protocol.md` §5 item 6 (before the code), `docs/research.md` §8, the README's keypad section, and `CLAUDE.md`.

## Steps

1. **Protocol, then logic,** test-first: `open` before `hello` is dropped and after it is kept, a tap on the fake board
   reaches the callback, and an id finds its session or nothing.
2. **Connect it in the app,** build, and have the owner tap one Terminal session while another app is in front. *Stop and
   rethink if the app doesn't come forward.*
3. **Manual checks (owner),** below.
4. **Docs,** then `/milestone-wrap`. Mark M5 in the keypad repo if the owner asks.

## Manual checks (owner)

The installed Tether has to be quit first, because only one copy can run.

1. Tap a session in each app you use: Terminal, iTerm2, VS Code, the Antigravity App and IDE. Each lands where a notch click does.
2. Tap a finished session: its key and its notch row stop alerting.
3. End a session and tap its key at once: nothing opens.
4. Tap two keys within a second: the second session ends up in front.
5. Turn the setting off, tap a key before "Disconnected" shows, and turn it on again: nothing opens.

## Risks

- **macOS refuses to bring the app forward** (see "Not known"). Step 2 checks this before anything else is built on it.
- **Two quick taps:** a Terminal or iTerm2 jump selects its tab a second time, up to about a second later, so the first tap could
  win. The notch has the same gap, but nine keys make it easier to hit. If check 4 fails, a new jump cancels the one before it.

## Open questions

- None.

## Progress

- 2026-12-31: plan written and approved. Baseline is 298 tests passing.
- 2026-12-31: step 1 done, test-first: protocol §5 item 6, early taps dropped, `KeypadLink`'s `onOpen`, and
  `SessionStore.key(forID:)`. 301 tests passing.
- 2026-12-31: step 2, built: `KeypadController` passes taps to the jumper, and notifications use the shared lookup.
- 2026-12-31: step 2 done: the owner tapped a Terminal session with another app in front, and Terminal came forward with the
  right tab. macOS doesn't need a click for this.
- 2026-12-31: step 4, docs written ahead of the checks: README, `CLAUDE.md`, `docs/research.md`.
- Step 3, manual checks (owner):
  - [x] 1a. Terminal: the right tab.
  - [x] 1b. iTerm2, VS Code, the Antigravity App and IDE, whichever are in use.
  - [x] 2. Tapping a finished session clears its alert on the keypad and in the notch.
  - [x] 3. Tapping the key of a session that just ended opens nothing.
  - [x] 4. Two taps within a second end at the second session.
  - [x] 5. A tap made while the setting is off opens nothing when it's turned back on.
- 2026-12-31: step 3 done: the owner reported that all five checks passed, with apps they don't use skipped in 1b. The fix for
  two quick taps wasn't needed.

## Handoff

- **State:** tapping a key on the desk keypad opens its session, as a click in the notch does. Every "done when" item is met:
  1 to 3 by the owner's checks, 4 by a unit test and the owner's check, 5 by the last test run and build.
- **Open issues:** none known. Two quick taps passed by hand, but the gap under Risks is still there in theory. If the first
  tap ever wins, have a new jump cancel the one before it in `JumpController`.
- **Not released.** The version is still 0.1.5, and the README says the keypad is coming in the next release. The owner decides
  when to ship.
- **Outside this repo:** M5's row in `~/Code/tether-keypad/MILESTONES.md` still says Backlog. Next there is its M6, a week of
  use at the desk, which needs no code.
- **Deferred:** nothing.
- **Next:** development is otherwise paused and M11 stays parked, so the §8 table has nothing to start. Starter prompt for
  after the week of use:
  > Plan fixes from a week of using the desk keypad (M6 in ~/Code/tether-keypad/MILESTONES.md). I'll tell you what I noticed.
  > Read this repo's CLAUDE.md, the Handoff in .claude/plans/2026-12-31-m13-keypad-tap-to-open.md, and docs/protocol.md §5. Add
  > a row in the docs/research.md §8 table. Write a plan before any code, and work on a new branch.
