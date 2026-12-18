# Tether

A macOS app that lives in the MacBook notch and tells you when an AI coding agent needs you: when it's
waiting for input, asking for permission, or finished. It will support Claude Code and Google Antigravity.

> **Status: early development.** Right now Tether is a menu bar icon plus a menu listing each Claude Code
> session (project folder, state, age). The icon shows the session that most needs you. Hooks are set up by
> hand (below). An automatic installer, the notch UI and Antigravity support come in later milestones. See
> [docs/research.md §8](docs/research.md#8-mvp-plan-small-milestones).

Requires macOS 26 or later. MIT licensed.

## Build and run

Open `Tether/Tether.xcodeproj` in Xcode and press ⌘R, or from the command line:

```sh
xcodebuild -project Tether/Tether.xcodeproj -scheme Tether -destination 'platform=macOS' build
swift test --package-path TetherCore     # logic tests
```

Tether has no Dock icon. Look for a circle in the menu bar.

## Connect Claude Code (manual, for now)

Tether listens on a Unix socket at `~/Library/Application Support/Tether/tether.sock`. Until the bundled
`tether-hook` helper exists (M3), a development script, [`scripts/dev-hook.sh`](scripts/dev-hook.sh), stands
in for it. It wraps each hook's JSON in Tether's envelope ([docs/protocol.md](docs/protocol.md)), adds the
Claude process's PID so Tether can tell when a session's terminal closes, and sends it with macOS's `nc`.

Add these hooks to `~/.claude/settings.json` (or `$CLAUDE_CONFIG_DIR/settings.json`), changing the path if
your clone isn't at `~/Code/tether`. If the file already has a `hooks` key, merge the entries into it instead
of replacing it. Each event uses the same entry:

```json
{ "hooks": [{ "type": "command", "timeout": 5,
    "command": "f=\"$HOME/Code/tether/scripts/dev-hook.sh\"; [ -x \"$f\" ] || exit 0; exec \"$f\" claude-code" }] }
```

Events: `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`,
`PermissionRequest`, `Notification`, `SubagentStart`, `SubagentStop`, `Stop`, `StopFailure`, `Interrupt`,
`SessionEnd`. Each key maps to a one-element array holding the entry above.

Check that the file is still valid JSON. A broken `settings.json` affects all of Claude Code. (`plutil -lint`
doesn't work here: it checks property lists, not JSON.)

```sh
osascript -l JavaScript -e 'function run(a){ JSON.parse($.NSString.stringWithContentsOfFileEncodingError(a[0], $.NSUTF8StringEncoding, null).js); return "valid JSON" }' ~/.claude/settings.json
```

Claude Code picks up settings changes while it's running.

- **Each session** gets a row in the menu: project folder, state (working, needs permission, needs input,
  finished) and how long it's been in that state. Click a finished row to mark it as seen.
- **Sessions disappear** when you `/exit`, when the `claude` process ends (checked every 15 s), or after an
  hour without events if Tether doesn't know the process.

**When Tether isn't running**, the hooks do nothing: the script exits at once with no output. If the script
itself is missing, the `[ -x … ] || exit 0` guard does the same.

**To test without Claude:**

```sh
echo '{"hook_event_name":"Stop","session_id":"test","cwd":"/tmp/demo"}' | nc -U "$HOME/Library/Application Support/Tether/tether.sock"
```

**To record payloads** for test fixtures, start Claude with `TETHER_RECORD_DIR=<folder> claude`. Recordings
contain your prompts: scrub them before committing.

**To remove:** delete the entries from `settings.json`.

## Privacy

Tether makes no network calls and collects no analytics. Hook payloads, which include your prompts, are
never logged above debug level.
