# Hooks install automatically, with a notice and Undo

- **Status:** Accepted
- **Date:** 2026-12-13

Tether only works once its hook is in each agent's config file (`~/.claude/settings.json`,
`~/.gemini/config/hooks.json`). Those files belong to other tools, and a bad edit can disable every hook
the user has. We decided that **on first launch, Tether installs its hooks for each agent it detects, then
shows a notice listing exactly what changed in which file, with an Undo button.** Tether never installs
without showing that notice.

The rule that makes auto-install safe is this: **once the user undoes or uninstalls for an agent, Tether
records it and never reinstalls automatically for that agent.** Reinstalling is a manual action in
settings. All the other file-safety rules still apply: refuse any file that doesn't parse and leave it
untouched, back up before the first change, write atomically to the symlink's real target, keep the
file's permissions, and add or remove only Tether's own entries. Undo restores the exact original bytes.
We chose this because an alert app that needs a setup step before it does anything loses users at that
step, while the notice and Undo keep the change visible and easy to reverse. Whether an agent installed
after Tether's first launch is also auto-installed is still an open question.

## Considered options

- **An explicit "Install hooks" button** (originally recommended): nothing changes until the user
  agrees. Rejected because it adds a setup step before the app does anything.
- **Manual setup:** the user pastes a snippet into each config file. Rejected because it's error-prone
  and a malformed `hooks.json` silently disables all of the user's Antigravity hooks.
- **Auto-install with a notice and Undo, and never reinstall after an undo:** chosen.

Details: [docs/research.md §9](../research.md#9-decisions-from-review-2026-12-13)
