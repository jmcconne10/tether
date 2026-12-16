# Tether

A macOS app that lives in the MacBook notch and tells you when an AI coding agent needs you: when it's
waiting for input, asking for permission, or finished. It will support Claude Code and Google Antigravity.

> **Status: early development.** Right now Tether is a menu bar icon that shows whether Claude Code is
> idle, working or done. Hooks are set up by hand (below). An automatic installer, the notch UI and
> Antigravity support come in later milestones. See [docs/research.md §8](docs/research.md#8-mvp-plan-small-milestones).

Requires macOS 26 or later. MIT licensed.

## Build and run

Open `Tether/Tether.xcodeproj` in Xcode and press ⌘R, or from the command line:

```sh
xcodebuild -project Tether/Tether.xcodeproj -scheme Tether -destination 'platform=macOS' build
swift test --package-path TetherCore     # logic tests
```

Tether has no Dock icon. Look for a circle in the menu bar.

## Connect Claude Code (manual, for now)

Tether listens on a Unix socket at `~/Library/Application Support/Tether/tether.sock`. Two Claude Code hooks
send their event JSON to that socket using macOS's built-in `nc`.

Add this `hooks` key to `~/.claude/settings.json` (or `$CLAUDE_CONFIG_DIR/settings.json` if you set that
variable). If the file already has a `hooks` key, add the two entries to it instead of replacing it.

```json
"hooks": {
  "UserPromptSubmit": [
    { "hooks": [{ "type": "command", "command": "nc -U \"$HOME/Library/Application Support/Tether/tether.sock\" 2>/dev/null; exit 0" }] }
  ],
  "Stop": [
    { "hooks": [{ "type": "command", "command": "nc -U \"$HOME/Library/Application Support/Tether/tether.sock\" 2>/dev/null; exit 0" }] }
  ]
}
```

Check that the file is still valid JSON. A broken `settings.json` affects all of Claude Code. (`plutil -lint`
doesn't work here: it checks property lists, not JSON.)

```sh
osascript -l JavaScript -e 'function run(a){ JSON.parse($.NSString.stringWithContentsOfFileEncodingError(a[0], $.NSUTF8StringEncoding, null).js); return "valid JSON" }' ~/.claude/settings.json
```

Claude Code picks up settings changes while it's running. Opening a new `claude` session also works.

- **Submit a prompt:** the icon changes to a dotted circle (working).
- **Claude finishes:** it changes to a checkmark (done). **Mark as Seen** in the menu clears it.

**When Tether isn't running**, the hook does nothing: `nc` fails at once because the socket is gone,
`2>/dev/null` hides the error, and `exit 0` tells Claude Code everything is fine.

**To test without Claude:**

```sh
echo '{"hook_event_name":"Stop"}' | nc -U "$HOME/Library/Application Support/Tether/tether.sock"
```

**To remove:** delete the two entries from `settings.json`.

## Privacy

Tether makes no network calls and collects no analytics. Hook payloads, which include your prompts, are
never logged above debug level.
