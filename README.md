# Tether

A macOS app that lives in the MacBook notch and tells you when an AI coding agent needs you: when it's
waiting for input, asking for permission, or finished. It supports Claude Code and Google Antigravity.

> **Status: early development.** Tether shows your Claude Code and Antigravity sessions in the notch (or in a pill at
> the top of a display without one) and in a menu bar item, and installs its own hooks. It plays a sound
> when a session needs you and can show a macOS notification, but stays quiet while that session's app is in front.
> Jumping back to the right terminal and approving from the notch come in later milestones. See
> [docs/research.md §8](docs/research.md#8-mvp-plan-small-milestones).

Requires macOS 26 or later. MIT licensed.

## Build and run

Open `Tether/Tether.xcodeproj` in Xcode and press ⌘R, or from the command line:

```sh
xcodebuild -project Tether/Tether.xcodeproj -scheme Tether -destination 'platform=macOS' build
swift test --package-path TetherCore     # logic tests
```

Tether has no Dock icon. Look for a circle in the menu bar.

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
  finished) and how long it's been in that state. Click a finished row to mark it as seen.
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

## Privacy

Tether makes no network calls and collects no analytics. Hook payloads, which include your prompts, are
never logged above debug level.
