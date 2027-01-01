# M12: Desk keypad

Branch: `m12-desk-keypad` (off `main`).

**Approved:** 2026-12-31

This is M4 ("Tether sends") in `~/Code/tether-keypad/MILESTONES.md`, requested by the owner on 2026-12-31 while other
Tether development is paused. It doesn't resume M11.

## Goal

An optional setting, off by default, that shows Tether's sessions on the owner's desk keypad: a small USB touchscreen with
nine keys, one per session.

**Done when:**
1. Real sessions show on the keypad and match the notch: project, agent, state, guess and age.
2. A session keeps its key for as long as it lives.
3. With the setting off (the default), Tether opens no USB device and doesn't look for one.
4. Unplugging and replugging recovers by itself. So does quitting and reopening Tether.
5. A missing, stuck or wrong board never slows the notch, the alerts or an agent.
6. No project name is sent before the board says `hello`, and nothing beyond decision 6 is ever sent.
7. Logic tests pass and the app builds.

## Out of scope

- **Opening a session from a tap.** That's the keypad's M5. Here a tap is received and ignored.
- Firmware changes, Wi-Fi, shortcuts, and allow or deny from the keypad.
- A release. The owner decides when this ships.

## What we know

From the keypad's M3 handoff and `BOARD.md`, measured on the real board:
- The USB ID is 303A:1001, which other Espressif boards may share.
- Opening the port doesn't restart the board. Turning DTR and then RTS off does.
- The board says "Disconnected" after 15 s without a message, and drops lines over 8,192 bytes.
- It answers a `hello` from the Mac with its own. It also prints startup text that isn't JSON.

Checked on this Mac while planning, 2026-12-31:
- IOKit's public API finds `/dev/cu.usbmodem101` by USB ID in about 7 ms, without opening it. It also gives each plug-in
  an ID of its own. So Tether doesn't need `arduino-cli`, which the fake script uses.
- The app isn't sandboxed, so no USB entitlement should be needed. Step 4 confirms this in the real app.

## Key decisions

1. **The setting** is a "Show on Desk Keypad" toggle in the menu. While it's on, one line below it says "Keypad: connected",
   "Keypad: not found" or "Keypad: not responding". Everyone sees the toggle, though few people own the hardware.
2. **Keys follow rows, not raw sessions,** so a subagent stays folded into its root as in the notch. A new row takes the
   lowest free key and keeps it until the row goes away, including while the board is unplugged.
3. **More than nine rows:** the extra ones are counted in `more`. When a key frees up, the hidden row that most needs the
   user gets it. Keys never move to make room, so a hidden session can need the user without the keypad showing it. The
   notch still does.
4. **Nothing but `hello` is sent until the board answers.** Tether asks once a second for 10 s. If no answer comes, it
   closes that port and leaves it alone until it's replugged or the setting is turned off and on, so it doesn't keep
   disturbing someone's other Espressif board. A port that has answered once is always retried.
5. **One background queue owns the port.** The main thread only hands it the latest list. Writes give up after 2 s, and a
   failed read or write closes the port and starts looking again, every 3 s. Pending output is discarded before closing,
   because closing a serial port can otherwise wait for a stuck board.
6. **What's sent:** project name, agent, state, guess, age, and the session ID, which a tap needs later. A failed session
   sends `failed`, never its error text. Project names are cut to 64 bytes so that a full list fits in one line.
7. **When it's sent:** when something the keypad shows changes, and every 5 s. Most hook events change nothing it shows, so
   they send nothing. Age is worked out at send time. A `hello` from the board also gets the list at once, which covers a
   board that restarted.
8. **The port is opened for Tether alone** (`TIOCEXCL`). An upload or the fake script then fails with "busy" instead of
   the two garbling each other. Turn the setting off before uploading.
9. **No new packages.** IOKit and POSIX calls only. DTR and RTS are never touched.

## Files

TetherCore, new folder `Keypad/` (test-first with the `tdd` skill):
- `KeypadSlots.swift`: which row has which key (decisions 2 and 3).
- `KeypadMessage.swift`: rows to the JSON line, and the board's lines to `hello`, `open` or ignored.
- `KeypadConversation.swift`: decisions 4 and 7 as a value type. Given bytes and the time, it says what to send.
- `SerialPort.swift`: opens, reads, writes and closes. Tested with a pseudo-terminal, so no board is needed.
- `KeypadFinder.swift`: finds ports by USB ID with IOKit. Checked by hand.
- `KeypadLink.swift`: the background loop that joins these. The finder is injected, so reconnecting can be tested.

App:
- `Keypad/KeypadController.swift`: the setting, watching `SessionStore`, and the status line.
- `SessionPresentation.swift` stays the one source of agent names. `AppDelegate.swift` and `TetherApp.swift` wire it up.

Docs: `docs/protocol.md` (a new keypad section, before the code), `docs/research.md` §8, the README (the setting, and
**Privacy**), and `CLAUDE.md` (the architecture and privacy rules).

## Steps

1. **Write the messages into `docs/protocol.md`,** including the `hello` that the Mac sends.
2. **Slots and messages,** test-first: a key kept through changes, a freed key reused, ten or more rows, subagents, every
   state, guesses, no error text, long and non-English names, and nine of the longest names under 8,192 bytes.
3. **Conversation, port and link,** test-first: no names before `hello`, once-a-second asking, giving up after 10 s, startup
   text skipped, a line split across reads, the 5 s resend, a board that stops reading, and unplug then replug.
4. **Finder, setting and menu.** Build, then run it with the real board. *Stop and rethink if the signed app can't open the port.*
5. **Checks without the owner:** with the setting off, `lsof` shows no `/dev/cu.usbmodem*` held by Tether. With it on and no
   board, CPU use stays near zero.
6. **Manual checks (owner),** below.
7. **Docs,** then `/milestone-wrap`. The owner marks M4 in the keypad repo, or asks for it.

## Manual checks (owner)

1. Run a few Claude Code and Antigravity sessions and compare the keypad with the notch through working, permission,
   input, finished, seen and ended.
2. Unplug and replug the board. Then quit Tether, see "Disconnected" within 15 s, and reopen it.
3. Turn the setting off: the keypad says "Disconnected" within 15 s and the fake script can use the port.

## Risks

- **Another Espressif board on the same Mac** gets up to 10 short `hello` lines per plug-in. It never gets project names.
- **Sleep:** the board may lose power or keep its port. Both should recover through decision 5. Check it in step 6.
- **Uploading firmware with the setting on** fails until it's turned off. The docs need to say so.

## Open questions

- None.

## Progress

- 2026-12-31: plan written and approved.
- 2026-12-31: step 1 done: `docs/protocol.md` §5. Baseline is 276 tests passing.
- 2026-12-31: step 2 done, test-first: `KeypadSlots`, `KeypadMessage` (and `KeypadList.swift`, a file the plan didn't list).
- 2026-12-31: step 3 done, test-first: `KeypadConversation`, `SerialPort`, `KeypadLink`. 298 tests passing. The link tests use
  a pseudo-terminal, which ignores `TIOCEXCL`, so exclusive access is checked on the real board instead.
- 2026-12-31: step 4, built: finder, setting and menu. **Not yet run in the app**, because the installed Tether was running.
  A throwaway program using the same TetherCore code on the real board, with made-up sessions: connected in 0.02 s, a second
  open refused ("Resource busy"), port free within 0.3 s of stopping, still connected after 20 s.
- 2026-12-31: step 5, partly: 2 ms of CPU in 20 s with no board (same program). Still to do in the app: `lsof` with the setting off.
- 2026-12-31: step 7, docs written ahead of the checks: README, `CLAUDE.md`. Nothing is committed yet.
- 2026-12-31: step 5 done: the development copy, setting off (the default), holds no serial device and has no keypad thread.
- 2026-12-31: step 4 done: the app itself opens the port, and the setting survives a relaunch.
- Step 6, manual checks (owner):
  - [x] Quitting Tether shows "Disconnected" within 15 s; on reopening, Tether takes the port again by itself.
  - [x] The keypad matches the notch in every state, and each session keeps its key.
  - [x] Unplug and replug.
  - [x] Sleep and wake.
  - [x] Setting off: "Disconnected" within 15 s, and the fake script can connect.
- 2026-12-31: step 6 done: the owner reported that all of the checks above worked. Next: wrap.

## Handoff

- **State:** with "Show on Desk Keypad" on, real sessions show on the keypad and match the notch, and it recovers from an
  unplug, sleep and a Tether restart. Off, which is the default, Tether opens no USB device. Every "done when" item is met:
  1, 2 and 4 by the owner's checks, 3 by `lsof`, 5 and 6 by the link tests, 7 by the last test run and build.
- **Open issues:** none known. After Tether restarts, the keys are empty until each session next does something, because
  Tether doesn't save sessions.
- **Not released.** The version is still 0.1.5, and the copy in `/Applications` doesn't have this. The owner decides when to ship.
- **For the keypad's M5 (tap to open):** `KeypadConversation.receive` already returns `.open(id:)`, and `KeypadLink.talk`
  ignores it. The id is `SessionKey.description`. Look it up in `store.sessions` the way `AlertController.start` does for a
  clicked notification, then call `jumper.jump(to:)`. A tap on a session that has ended finds nothing and does nothing.
- **Outside this repo:** M4's row in `~/Code/tether-keypad/MILESTONES.md` still says Backlog. The build plan in the owner's vault
  still lacks the Mac's `hello` and the landscape layout.
- **Deferred:** taps (the keypad's M5).
- **Next:** development is otherwise paused and M11 stays parked, so the §8 table has nothing to start. Starter prompt for M5:
  > Plan tap to open for the desk keypad (M5 in ~/Code/tether-keypad/MILESTONES.md). Read this repo's CLAUDE.md, the M5 row, the
  > Handoff in .claude/plans/2026-12-31-m12-desk-keypad.md, and docs/protocol.md §5. Add it as a row in the docs/research.md
  > §8 table. Write a plan before any code, and work on a new branch.
