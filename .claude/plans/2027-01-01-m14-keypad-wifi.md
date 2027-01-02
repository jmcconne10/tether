# M14: Desk keypad over Wi-Fi

Branch: `m14-keypad-wifi` (off `main`).

**Approved:** 2027-01-01

This is M8 ("Tether over Wi-Fi") in `~/Code/tether-keypad/MILESTONES.md`, requested by the owner on 2027-01-01 while other
Tether development is paused. It doesn't resume M11.

## Goal

The keypad shows real sessions and opens them from a tap with no cable to the Mac. It's set up once over USB, in Tether, and is
off by default. USB keeps working.

**Done when:**
1. The owner sets up Wi-Fi in a Tether window, with the keypad plugged in, and no script.
2. With the keypad on a charger, real sessions match the notch, and a tap opens the right session.
3. It recovers by itself when Tether, the Mac (sleep), the keypad or the router restarts.
4. Plugging the keypad into the Mac switches it to USB, and unplugging it switches it back.
5. With Wi-Fi off, which is the default, Tether opens no network port, announces nothing, and macOS asks for no permission.
6. A device without the key gets no session data, and can't send a tap.
7. A missing, silent or hostile device never slows the notch, the alerts or an agent.
8. The Wi-Fi password is never saved on the Mac, and neither it nor the key is ever logged.
9. Logic tests pass, on GitHub too, and the app builds.

## Out of scope

- Firmware changes. `m7-wifi` in the keypad repo already does its half. If a check finds a bug there, stop and tell the owner.
- More than one keypad, Mac or saved network, and use away from home.
- Firmware updates over Wi-Fi, and allow or deny from the keypad.
- A release. The owner decides when this ships.

## What we know

From the keypad's M7 handoff and `BOARD.md`, measured on the real board:
- The keypad connects to the Mac. It looks for `_tether-keypad._tcp` once USB has been quiet for 15 s.
- TLS 1.2 with `TLS_PSK_WITH_AES_128_GCM_SHA256`, a 32-byte key and the identity `tether-keypad` works with Apple's Network
  framework. A wrong key is refused.
- After connecting, the messages are the same as over USB. While Tether talks over USB, the keypad closes Wi-Fi and ignores it.
- Setup is accepted over USB only. `ok` means the details were saved, **not** that the keypad joined the network.
- The keypad holds one key. Setting it up from Tether stops the fake script's Wi-Fi mode from working until that's set up again.

Read while planning, 2027-01-01:
- **macOS asks the user before an app may announce itself** ("Local Network", Apple's TN3179). The app needs a reason and the
  service type in its Info.plist. Programs run from a terminal are exempt, so the M7 tests say nothing about this.
- On this Mac's macOS 26.4, that answer can be switched in System Settings but not reset to "not asked". That needs 27.2.
- macOS's firewall is off on this Mac. When it's on, it lets downloaded signed apps through by default.
- Tether has only a menu, with no settings window, and a menu can't hold a password field.
- The keypad link tests failed once on GitHub (M13's first run) and passed on the same commit in the next run. Their limits are
  20 to 200 ms, which is too tight for a busy machine.

## Key decisions

1. **A small "Desk Keypad Wi-Fi" window,** opened by one new menu item below the keypad's status line. It has the network name
   and password, **Set Up**, a **Connect over Wi-Fi** switch, and **Forget**. The menu item shows only while "Show on Desk
   Keypad" is on, because that setting still controls everything about the keypad.
2. **Set Up needs the keypad plugged in and connected.** It sends the details over USB after `hello`, and turns Wi-Fi on once
   the keypad says it saved them. The window then says to move the keypad to a charger, and stays open until it shows
   "Connected over Wi-Fi", because "saved" doesn't prove that the password was right. The user types the network name: reading
   it from macOS would need the Location permission.
3. **Each failure has its own message:** not plugged in, refused, or no answer within 5 s, which means the firmware is older.
4. **One key per Mac, made by Tether and kept in a file only the user can read,** in Tether's support folder. (The Keychain was
   the first choice, but step 1 ruled it out.) It's saved *before* it's sent, so a lost answer can't leave the
   two sides with different keys. Setting up again reuses it. The Wi-Fi password is never stored: Tether forgets it once it's sent.
5. **Forget deletes the Mac's key and turns Wi-Fi off.** A lost keypad then gets nothing. If the keypad is plugged in, it's told
   to forget too. If it isn't, the window says that the keypad still holds the Wi-Fi password.
6. **A `KeypadWifiLink` beside `KeypadLink`,** not one class that does both. USB is a port read on its own thread, and the
   Network framework calls back on a queue. They share the messages, the list and `KeypadConversation`, which has the rules.
7. **Both links run while Wi-Fi is on,** and the keypad chooses. It sends each tap over the one it's using, so no tap counts twice.
   The status line says "connected by USB" or "connected over Wi-Fi".
8. **The newest connection that passes the key check wins.** A keypad that lost power doesn't say goodbye, so its old connection
   would otherwise block it. Unanswered data also closes a connection after 10 s.
9. **Strangers are limited:** at most 4 unfinished connections, 5 s each, and only from the local network. Nothing is sent
   before the key check.
10. **At most one unsent list at a time.** If the keypad reads slowly, it gets the newest list next, not a backlog.
11. **It announces itself as "Tether",** not with the Mac's name. Others on the network can still see that Tether is running on
    this Mac. The window says so.
12. **If macOS blocks local network access,** the menu and the window say so and open the right page of System Settings.
13. **No new packages.** Network, Security and CryptoKit come with macOS.

## Files

TetherCore, `Keypad/` (test-first with the `tdd` skill):
- `KeypadMessage.swift`: the `wifi` message and its answer, with the length rules checked before sending.
- `KeypadLink.swift`: sends the setup to a connected keypad and reports saved, refused or no answer.
- `KeypadWifiLink.swift`: new. Decisions 8 to 11.
- `KeypadKey.swift`: new. Makes the key, and stores it in a file whose path is passed in, for tests.
- `KeypadLinkTests.swift`: longer limits, so that a slow machine doesn't fail them.

App:
- `Keypad/KeypadController.swift`: the Wi-Fi setting, both links, and one status.
- `Keypad/KeypadWifiWindow.swift`: new. Built like `InstallNotice.swift`, floating so it can't open behind other apps.
- `TetherApp.swift`: the menu item and status. `Tether/Info.plist`: the reason and the service type.

Docs: `docs/protocol.md` §5 (before the code), `docs/research.md` §8 and what step 1 finds out about macOS, the README (setup and
**Privacy**), and `CLAUDE.md` (§9 and the privacy rule, which now allows no network use except update checks).

## Steps

1. **Prove the signed app can do it.** A minimal listener in the real app, off unless a debug setting is on, using the key already
   on the board from the fake script. See what macOS asks, what a refusal looks like to the app, and whether the board connects.
   Also check whether the development and released copies can both read one Keychain item without a password prompt. Record
   the facts. *Stop and bring back options if the board can't connect to the signed app.*
   If the Keychain prompts, use a file only the user can read, in Tether's support folder.
2. **Protocol, then steadier tests:** `docs/protocol.md` §5, and the timing fix in `KeypadLinkTests`.
3. **Setup over USB,** test-first: good details, a name or password that's too long, refused, no answer, not connected, forget,
   and nothing sent before `hello`.
4. **Wi-Fi link,** test-first, over a real encrypted connection inside the Mac, with no Bonjour so that it also runs on GitHub: the
   right key gets sessions, and a wrong key or none gets nothing. A tap arrives, a new connection replaces a silent one,
   strangers hit the limit, and stopping closes the port.
5. **Setting, window and menu.** Remove step 1's debug setting. Build and run with the real board.
6. **Checks without the owner:** with Wi-Fi off, `lsof` shows no listening port for Tether and `dns-sd` finds no service. With it
   on and no keypad, CPU use stays near zero. The log has no password or key.
7. **Manual checks (owner),** below.
8. **Docs,** then `/milestone-wrap`.

## Manual checks (owner)

Quit the installed Tether first, because only one copy can run. The board needs the `m7-wifi` firmware, which it has now.

1. Set up Wi-Fi in the window, including pasting the password. Move the keypad to a charger: the window says "Connected over Wi-Fi".
2. Compare the keypad with the notch through a few real sessions, and tap some to open them.
3. Quit and reopen Tether, put the Mac to sleep and wake it, and restart the keypad. Each time the keys come back.
4. Restart the router. This also closes an open check in the keypad's M7.
5. Plug the keypad into the Mac, see "connected by USB", and tap a key. Unplug it, and Wi-Fi comes back.
6. Set it up once with a wrong Wi-Fi password: the window never says "Connected over Wi-Fi", and setting it up again fixes it.
7. Turn off Local Network for Tether in System Settings and restart Tether: the menu says what's wrong. Turn it back on.
8. Turn Wi-Fi off: "Disconnected" within 15 s.
9. Use Forget with the keypad plugged in, then set it up again.

## Risks

- **The Local Network permission.** macOS may treat the development and installed copies as different apps, and Apple documents
  odd behavior with several copies. Step 1 looks at this before anything is built on it.
- **Some routers keep devices from seeing each other.** Tether can't tell that apart from a wrong password, so the window lists
  both as things to check.
- **The keypad stores the Wi-Fi password and key unencrypted.** Someone holding it could read them. The window says so.
- **Someone who gets the key later could read traffic they recorded earlier,** because this type of encryption has no protection
  against that. It would show project names, agents, states and ages.
- **The keypad's Wi-Fi firmware isn't merged or pushed.** It has to be public before a Tether release mentions Wi-Fi.

## Open questions

- None.

## Progress

- 2027-01-01: plan written and approved. M13 merged into `main` as #14. Baseline is 301 tests passing.
- 2027-01-01: step 1, Keychain: **not usable.** Two throwaway programs signed like the development and released copies could
  not read each other's item without a password prompt (-25293 with prompts turned off). As step 1 says, the key goes in a
  file only the user can read, in Tether's support folder. This changes decision 4.
- 2027-01-01: step 1, **the board connects to the signed app** (development copy, real board, no cable to the Mac). The listener
  was ready at once, the service was announced 4.5 s later, and the board passed the key check and said hello 8.5 s after
  launch. `acceptLocalOnly` doesn't get in the board's way. The test code is `KeypadWifiProbe.swift` and a few lines in
  `AppDelegate.swift`, switched on with `open Tether.app --args -keypadWifiProbe YES`. Remove both in step 5.
- On this Mac, `defaults read/write io.github.jmcconne10.tether` uses a different preferences copy from the one the app reads.
  Read `~/Library/Preferences/io.github.jmcconne10.tether.plist` by path, or pass settings as launch arguments.
- 2027-01-01: step 1, **a refusal is silent.** With Local Network off for Tether, a new launch gets `listener: ready` and then
  nothing for 35 s: no error, and no announcement. So for decision 12, Tether treats "ready but not announced after 10 s" as
  probably blocked (an allowed launch took 4.5 s), and words it as a guess. Turning the switch off doesn't affect a copy that's
  already running: it stayed announced and the board kept connecting. So manual check 7 needs a restart of Tether.
- 2027-01-01: step 1 done. Switched back on, the running listener stayed silent for at least 40 s. After a restart of Tether it
  was announced in 0.7 s and the board was back in 4 s. So the Wi-Fi link starts a new listener whenever it isn't announced
  after 10 s. Whether that's enough without restarting Tether is for manual check 7. Not confirmed: whether macOS showed its
  prompt on the first launch. The first announcement took 4.5 s, which fits someone clicking Allow.
- 2027-01-01: step 2 done: `docs/protocol.md` §5, and link tests that run one at a time with a 20 s limit on GitHub.
- 2027-01-01: step 3 done, test-first: `KeypadWifiSetup` (a file the plan didn't list) and `KeypadLink.setUpWifi`. Details are
  dropped if the board goes away before they're sent, so a password never waits for another board.
- 2027-01-01: step 4 done, test-first: `KeypadKeyFile` (the plan called it `KeypadKey`) and `KeypadWifiLink`. **A test found a hole:**
  with TLS session reuse on, which is Apple's default, a wrong key got in after a right one had connected from the same
  program. Reuse is now off in the app. Check on the real board that it still connects (step 5).
  The guards were written together with the first tests, so their tests were checked by breaking each guard in a copy.
- 2027-01-01: step 5 built: the setting, the window and the menu item. The temporary listener is gone. With the key from the fake
  script, the real app was announced, the board connected 1 s later and stayed connected for 75 s, with session reuse off.
  The setup window hasn't been used yet.
- 2027-01-01: step 6, mostly: with Wi-Fi off, no listening port and no announcement. With it on and a key no keypad has, 0.04 s of
  CPU in 20 s. Still to do: look for the key in the log after a real setup.
- 2027-01-01: step 8, docs written ahead of the checks: README, `CLAUDE.md`. The macOS facts are in `CLAUDE.md` §9.
- 2027-01-01: step 6, after the real setup: the key isn't in the saved log, and the key file is 0600. macOS doesn't save debug
  messages, so the logging calls were read too.
- Step 7, manual checks (owner):
  - [x] 1. Set up in the window, pasting the password, then move the keypad to a charger. 2027-01-01: connected with no cable, one
    steady connection for the 40 s watched. Pasting was confirmed in check 6.
  - [x] 2. The keypad matches the notch, and taps open sessions. 2027-01-01: both work over Wi-Fi.
  - [x] 3. Tether restart, Mac sleep, keypad restart. 2027-01-01: after a Tether restart the keypad was back in about 4 s. After
    the keypad lost power, Tether dropped the old connection, and a new one opened 18 s after that with no cable to the Mac. Mac
    sleep: the keypad showed "Disconnected", and the sessions came back after waking. It was
    still the same TCP connection, so a sleep long enough to need a new one hasn't been seen yet.
  - [x] 4. Router restart. 2027-01-02: the keypad reconnected by itself (reported by the owner; not timed).
  - [x] 5. USB takes over, and Wi-Fi comes back. 2027-01-01: on USB, the Wi-Fi connection closed. Unplugged, Wi-Fi was back in
    24 s, in the same Tether process. Taps opened the right session on both.
  - [x] 6. A wrong Wi-Fi password. 2027-01-01: "Saved", then "Waiting for the keypad", and never "Connected over Wi-Fi". Setting
    it up again with the right password fixed it.
  - [x] 7. Local Network off, with a restart of Tether, then on again. Does it recover without a restart? 2027-01-01: **yes.** Off and
    restarted, Tether was never announced and retried about every 11 s. Switched on again, the next new listener was announced in
    0.7 s and the keypad connected 1 s later, in the same process. The menu's message and its button work.
  - [x] 8. Wi-Fi off: "Disconnected" within 15 s. 2027-01-01: off, Tether closed its port and the connection. On again 33 s
    later, the keypad was back in 4 s. The keypad showed "Disconnected" in time.
  - [x] 9. Forget, then set up again. 2027-01-01: forgotten on the Mac and the keypad, then set up again and connected.
- 2027-01-02: step 7 done, all nine manual checks pass. Next: `/milestone-wrap`.

## Handoff (2027-01-02)

**State:** The desk keypad shows real sessions and opens them from a tap over Wi-Fi, set up once over USB in the "Desk Keypad
Wi-Fi" window. It's off by default, and USB still works. The work is committed on `m14-keypad-wifi`, not pushed or merged. M14 stays
*In progress* until the tests pass on GitHub.

**"Done when" check:**

| Criterion | Status | Evidence |
|---|---|---|
| 1. Set up in a window, no script | Met | Manual #1 |
| 2. On a charger, sessions match and taps open | Met | Manual #2 |
| 3. Recovers after Tether, Mac sleep, keypad or router restart | Met | Manual #3, #4. The connection survived the one sleep tried, so a longer sleep that breaks it is unseen |
| 4. USB takes over, and Wi-Fi comes back | Met | Manual #5 |
| 5. Off: no port, no announcement, no permission prompt | Met, except the prompt | Step 6 (`lsof`, `dns-sd`). Nobody noted whether a prompt appears with Wi-Fi off; no listener is created then |
| 6. Without the key: no data, no taps | Met | `KeypadWifiLinkTests` |
| 7. A missing, silent or hostile device slows nothing | Met | `KeypadWifiLinkTests` (silent, wrong key, limit of four); 0.04 s of CPU in 20 s with no keypad |
| 8. Password never saved, password and key never logged | Met | Step 6, log and code read; key file is 0600 |
| 9. Tests pass, on GitHub too, and the app builds | **Not verified on GitHub** | 319 pass here and the build succeeded (2027-01-02) |

**Open issues:**
- **GitHub tests.** `main` fails there since M13 (run 53156332085), all in `KeypadLinkTests`, on timing. This branch has the fix (step 2),
  but it has never run on GitHub.
- The keypad's Wi-Fi firmware (`m7-wifi` in `~/Code/tether-keypad`) must be public before a Tether release mentions Wi-Fi. That repo
  has uncommitted changes. Manual #4 also answers its M7 router check, which hasn't been recorded there.
- Not confirmed: whether macOS showed its Local Network prompt on the first launch.

**Deferred:** several devices at once → **M15** (today the newest connection replaces the last). Releasing M12 to M14: the owner decides.

**Tried and abandoned:** the Keychain for the key (step 1), and TLS session reuse (step 4).

**Useful for M15:** `docs/research.md` §8, "M15 and M16 in detail", has what was agreed. `KeypadWifiLink` allows one keypad, one key and one
fixed identity, and its encryption has no forward secrecy, so don't reuse those parts for the phone.

**Next:** push the branch and check the "Test" run. If it passes, mark M14 Done in the §8 table and in `CLAUDE.md`'s status line, and merge.
Then `/milestone-start` picks up M15.

**Starter prompt** (fallback):

```
Finish milestone M14 on the existing branch m14-keypad-wifi. Read CLAUDE.md, the M14 row in docs/research.md §8, and the Handoff in
.claude/plans/2027-01-01-m14-keypad-wifi.md. All that's left is the tests passing on GitHub: check the latest "Test" run for the branch,
and ask me before pushing. If it passes, mark M14 Done. Don't start M15 without my approval; it needs a plan first and a new branch.
```
