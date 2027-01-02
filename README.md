# Tether

**A simple way to keep track of all your AI coding agents, from your MacBook's notch.**

![Tether's list open under the notch, with four sessions: one needs permission, one needs input, one is finished and one is working](docs/images/sessions.png)

Tether makes it easy to manage multiple agents at once. Instead of checking each window to see who's stuck, you see
every session in one place, and Tether tells you when one is waiting for input, asking for permission, or finished.
Click it to go there. It supports Claude Code and Google Antigravity.

**It stays out of your way.** There's no Dock icon and no window to keep open, and it never takes focus from what you're
typing. Alerts shrink to a thin outline around the notch after a few seconds, and sounds stay quiet when you're already
in that session's app.

<p>
  <img src="docs/images/needs-permission.png" width="49%" alt="Orange outline: needs permission. The agent is waiting for your approval.">
  <img src="docs/images/needs-input.png" width="49%" alt="Blue outline: needs input. The agent is waiting for your reply.">
  <img src="docs/images/finished.png" width="49%" alt="Green outline: finished. The agent is done and ready for you.">
  <img src="docs/images/failed.png" width="49%" alt="Red outline: failed. The agent stopped because of an error.">
</p>

> **Status: first release (0.1).** Tether shows your Claude Code and Antigravity sessions in the notch (or in a pill at
> the top of a display without one) and in a menu bar item, and installs its own hooks. It plays a sound
> when a session needs you and can show a macOS notification, but stays quiet while that session's app is in front.
> Clicking a session takes you to it. You can approve or deny Claude Code's permission requests from the notch.

**Private by design.** Tether has no analytics, no account and no server. Your prompts and code never leave your Mac through
Tether. The only thing it connects to is GitHub, to check for updates, and you can turn automatic checks off.
[More on privacy](#privacy)

Requires macOS 26 or later. MIT licensed.

## Install

Download `Tether-<version>.dmg` from the [latest release](https://github.com/jmcconne10/tether/releases/latest), open
it and drag Tether to Applications. Or with Homebrew:

```sh
brew install --cask jmcconne10/tap/tether
```

Tether has no Dock icon. Look for a circle in the menu bar. It opens at login (turn that off with **Open at Login** in
the menu). If you open it straight from the disk image, it offers to move itself to Applications first and doesn't touch
your agents' settings until it has.

**Updates:** Tether checks for updates itself (it asks once whether to do this automatically) and installs them when you
agree. **Check for Updates…** in the menu checks now. Updates are signed, and Tether refuses one whose signature doesn't
match. With Homebrew, `brew upgrade` leaves Tether to update itself.

**Uninstall:** choose **Uninstall Claude Code Hooks** and **Uninstall Antigravity Hooks** in the menu, quit Tether, then
drag it to the Trash (or `brew uninstall --cask tether`; add `--zap` to also delete its settings). If you skip the first
step, the hooks left behind do nothing once the app is gone. Tether's own files are in
`~/Library/Application Support/Tether/`.

## Build from source

Open `Tether/Tether.xcodeproj` in Xcode and press ⌘R, or from the command line:

```sh
xcodebuild -project Tether/Tether.xcodeproj -scheme Tether -destination 'platform=macOS' build
swift test --package-path TetherCore     # logic tests
```

Debug builds don't check for updates. Releases are built by GitHub Actions; see [docs/releasing.md](docs/releasing.md).

## Connect Claude Code

Tether connects itself. On first launch, if Claude Code is set up on this Mac (`~/.claude`, or
`$CLAUDE_CONFIG_DIR`), Tether adds its hooks to `settings.json` and shows a notice listing exactly which events it
hooked, with **Undo**. Your other settings and hooks aren't touched, and the original file is backed up in
`~/Library/Application Support/Tether/backups/` first. If the file isn't valid JSON, Tether leaves it alone and
says so in the menu.

Each hook runs the small `tether-hook` helper inside `Tether.app`. The helper wraps the hook's JSON in Tether's
envelope ([docs/protocol.md](docs/protocol.md)), adds the Claude process's ID so Tether can tell when a
session's terminal closes, and sends it to Tether's socket at
`~/Library/Application Support/Tether/tether.sock`.

- **Each session** gets a row in the menu: project folder, state (working, needs permission, needs input,
  finished) and how long it's been in that state. Click a row to jump to the session and mark it as seen.
- **Sessions disappear** when you `/exit`, when the `claude` process ends (checked every 15 s), or after an
  hour without events if Tether doesn't know the process. Headless `claude -p` runs never show up.

**When Tether isn't running**, the hooks do nothing: the helper exits at once with no output. If Tether.app is
deleted, the hook command's `[ -x … ] || exit 0` guard does the same.

**To remove:** choose **Uninstall Claude Code Hooks** in the menu (or **Undo** in the notice). If nothing else
changed the file since, it's restored byte for byte; otherwise only Tether's entries are removed. Tether won't
add them again by itself; **Install Claude Code Hooks** in the menu puts them back. If you move Tether.app,
the next launch updates the hooks to the new location.

**To test without Claude:**

```sh
echo '{"hook_event_name":"Stop","session_id":"test","cwd":"/tmp/demo"}' | nc -U "$HOME/Library/Application Support/Tether/tether.sock"
```

## Connect Antigravity

This works the same way. If the Antigravity App, IDE or `agy` command line has been used on this Mac, Tether adds one entry
named `tether` to `~/.gemini/config/hooks.json`, the file all three share, and shows the same notice with **Undo**. It backs
the file up first, leaves your other hooks alone, and won't touch a file it can't safely edit. You don't need to
restart Antigravity.

- **Finished, and questions the agent asks you,** are reported by Antigravity, so those alerts aren't guesses.
- **Waiting for approval is a guess.** Antigravity doesn't tell hooks when it's waiting for you to approve something, so
  Tether guesses when a tool has started and then gone quiet, usually for 6 to 11 seconds. The session says **Probably waiting for
  approval**, in a dimmed color. The guess can be wrong, for example while a slow tool runs. To turn it off, uncheck **Guess When
  Antigravity Is Waiting for Approval** in the menu.
- **You approve in Antigravity,** not from the notch. Click the session to go there.
- **Cancelling isn't reported either.** A cancelled turn can show as working for up to 10 minutes. If you cancel at an
  approval prompt, the guess stays until your next message in that conversation, or for up to an hour.
- **Subagents** are grouped under the conversation that started them, and headless `agy -p` runs never show up.
- **Sessions disappear** after an hour without events, or sooner if the Antigravity process ends.

Tether's hooks only watch: they never allow or deny a tool, and Antigravity's own approval prompts work as before. As with
Claude Code, they do nothing when Tether isn't running or has been deleted.

**To remove:** choose **Uninstall Antigravity Hooks** in the menu (or **Undo** in the notice). The file is restored the same
way as Claude Code's, and Tether won't add the entry again by itself.

## Approving from the notch

When Claude Code asks for permission, open the notch to see the whole request with **Allow Once**, **Always** and **Deny**.
Claude's own prompt stays in the terminal, and whichever you answer first counts.

- **Always** appears only when Claude suggests a specific rule. The card shows the rule and where Claude Code saves it.
- **Deny** tells Claude you said no; it may try another way.
- For a long request, scroll to the end to enable Allow. Buttons also ignore clicks for the first half second.
- Questions and plan approvals have no buttons: click the row to go there. Antigravity has no way to answer for you yet.
- If you said yes in the terminal, the buttons go away when the tool finishes. Until then they do nothing.

Turn this off with **Approve from Notch** in the menu. If Tether quits, Claude's own prompt still works.

## Jumping to a session

Click a session in the notch, the menu or its notification:

| Session runs in | Where you land |
|---|---|
| Terminal | Its own tab, also when the window is minimized or full screen |
| iTerm2 | Its own tab and split pane |
| VS Code, Antigravity IDE | The window with that project open |
| Antigravity App, other terminals (Ghostty, Warp, …) | The app |

- **Permission:** to select a tab, macOS asks once per app whether Tether may control Terminal or iTerm2. If you
  refuse, the app still comes forward, and the menu links to the setting.
- **Editor terminals:** if you started the agent in an editor's built-in terminal, its window is picked only when you
  started it in a repository's root folder. Otherwise the editor just comes forward.
- **tmux** isn't supported yet: a click may only mark the session as seen.

## Desk keypad

*Coming in the next release.*

If you've built the [desk keypad](https://github.com/jmcconne10/tether-keypad), a small USB touchscreen with nine keys, turn
on **Show on Desk Keypad** in the menu. Each session gets a key, in the notch's colors, and keeps it until the session ends.
With more than nine sessions, the keypad shows how many didn't fit. Tap a key to open its
session, just like clicking it in the notch.

It's off by default, and while it's off Tether doesn't look for or open any USB device. While it's on, Tether keeps the
keypad's port to itself, so turn it off before uploading new firmware.

**Over Wi-Fi:** the keypad can also run from any charger, with no cable to your Mac. Plug it into the Mac once, choose
**Desk Keypad Wi-Fi…** in the menu, and enter your network name and password. Then move it to a charger.

- It needs a 2.4 GHz network, the same one your Mac is on, and keypad firmware with Wi-Fi support.
- macOS asks whether Tether may find devices on your local network. If you refuse, the keypad can't find your Mac. You can change
  that in System Settings, under Privacy & Security > Local Network. If the keypad isn't back within a minute, restart Tether.
- Plugged into the Mac, the keypad uses USB. About 20 seconds after you unplug it, it's back on Wi-Fi.
- If you lose the keypad, click **Forget Keypad**. It then gets nothing more from your Mac.

## Privacy

Tether collects no analytics. Its only calls to the internet are update checks to GitHub, which send no data about you
beyond what any download does. Hook payloads, which include your prompts, are
never logged above debug level.

With **Show on Desk Keypad** on, the keypad gets each session's project name, agent, state, age and ID over USB. It never gets
prompts, commands or agent messages.

Keypad Wi-Fi is a separate setting, also off by default. While it's on, Tether listens on your local network and announces itself
there as "Tether". Only a keypad you set up can connect, and the connection is encrypted. Tether doesn't save your Wi-Fi
password. The keypad does, unencrypted, so someone holding it could read it.

## Contributing

Tether is built to be extended, and help is very welcome, especially from people who use tools I don't.

- **More agents,** such as Codex, Gemini CLI or Cursor. Each one needs an adapter that translates its hooks into Tether's
  events, and an installer for its settings file. Start with [docs/protocol.md](docs/protocol.md).
- **More terminals,** such as Ghostty, Warp or tmux. Tether can already bring most terminal apps forward; what's
  missing is landing on the right tab. Start with
  [JumpPlanner.swift](TetherCore/Sources/TetherCore/Jump/JumpPlanner.swift) and
  [JumpController.swift](Tether/Tether/Jump/JumpController.swift).

Please open an issue before starting something big, so we can agree on the approach.
