# The hook helper lives inside the app bundle

- **Status:** Accepted
- **Date:** 2026-12-17

Agent hooks run `tether-hook`, and the path to it is written into other tools' config files
(`~/.claude/settings.json`, and in M5 `~/.gemini/config/hooks.json`). We decided that **the helper ships inside
the app at `Tether.app/Contents/Helpers/tether-hook`, hook commands use the running copy's absolute path, and
Tether recognizes its own entries as `command` hooks that run a file named `tether-hook` inside
`*.app/Contents/Helpers/`**. Each launch rewrites Tether's entries if the app has moved.

This is hard to reverse because the command shape ends up in users' files. Every later version of Tether must
keep recognizing entries written in this form, or uninstall and repair would miss them and leave stale hooks
behind.

We chose the bundle because it ties the hooks' life to the app's. Deleting Tether.app makes every hook a no-op
through the command's `[ -x "$f" ] || exit 0` guard (CLAUDE.md decision 2), and an app update replaces the helper
along with the app, already signed. The cost is path repair: the hooks point at wherever the app was when it last
launched, so moving the app leaves them doing nothing until the next launch. Two copies of Tether (a dev build
and a release) also keep rewriting the path to whichever launched last.

## Considered options

- **A stable copy in `~/Library/Application Support/Tether/bin/`:** the path never changes, so no repair is
  needed. Rejected: the helper outlives a deleted app and keeps running on every hook, and each update has to
  copy it out again.
- **A symlink in a stable location pointing into the bundle:** a stable path without a copy. Rejected: a dangling
  link after the app moves fails the same way as a stale path, and it adds a file outside the bundle to clean up.
- **Inside the bundle, absolute path, repaired on launch:** chosen.

Details: [M3 plan](../../.claude/plans/2026-12-17-m3-helper-claude-installer.md), decisions 1, 4 and 8.
