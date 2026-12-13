---
name: grill-with-docs
description: Stress-test Tether's architecture (docs/research.md, CLAUDE.md "Architecture decisions") or a feature plan in .claude/plans/ before any code is written for it. Runs a round-based interview on macOS-specific risks (notch and NSPanel behavior, multiple displays, hook install/uninstall safety, privacy, signing and notarization, and fitting a new agent into the TetherEvent protocol), and records resolved terms in GLOSSARY.md and hard-to-reverse decisions in docs/adr/. Use when the user says "grill", asks to review or challenge a plan or design, or is about to start a milestone or feature that has no grilled plan yet.
---

# Grill with docs (Tether)

Interview the user until you both understand the plan the same way, and write down what gets settled
as you go. **Don't write or change app code during a grilling session.** The output is decisions and
docs, not code.

## 1. Pick the target

The target is one of these:

- **The architecture.** `docs/research.md` plus the "Architecture decisions" section of `CLAUDE.md`.
  If `docs/research.md` doesn't exist yet, say so and grill `CLAUDE.md` alone. Don't invent research findings.
- **A feature or milestone plan** in `.claude/plans/`. If the user didn't name one, list the most recent
  plans and ask which one.

Read the target in full first, plus `GLOSSARY.md` and `docs/adr/` if they exist. For the event
protocol, read `docs/protocol.md`. Until it exists (it's created in M2), the schema and adapter mapping
tables are in `docs/research.md` §7. The decisions already made are in `docs/research.md` §9.

## 2. Work the design tree in rounds

Every decision branches into the decisions that depend on it. The **frontier** is every open decision
whose prerequisites are already settled. Ask the whole frontier in one round, then wait. A question
that depends on an answer still open in this round belongs to a later round.

Format each round like this. Word every question so that "yes" accepts your recommendation:

```
❓ **Q1 · <area>: <question title>**: <the question, with the concrete scenario and the options>

➡️ <your recommended answer and the one-line reason>

---

❓ **Q2 · …**
```

- **Facts are your job; decisions are the user's.** If a question depends on a fact (what a macOS API
  does, what an agent's hook payload contains, what's on disk), look it up yourself: read the files,
  Apple's documentation, the agents' documentation, or `reference/`. Never ask the user for a fact you
  could find. Say where each fact came from and whether you verified it or are inferring it.
- **`reference/notchi` is GPL-3.0.** You may learn from it, but never quote its code in a question,
  doc or ADR. `reference/claude-island` is Apache-2.0 (see the licensing table in `CLAUDE.md`).
- **This is a learning project.** When a question depends on a Swift or macOS concept (Spaces,
  window levels, `NSScreen`, App Translocation, the hardened runtime and so on), explain it in one or
  two sentences inside the question.
- **Use concrete scenarios, not abstractions.** "The user closes the MacBook lid with two external
  displays attached. Where does the notch UI go?" beats "How do we handle displays?"
- Keep rounds to about 3–6 questions. Prefer the questions where a wrong answer is expensive to undo.

## 3. Areas to probe

Cover each area that the target touches. These are starting points, not a script; skip what's
already settled in `CLAUDE.md` or an ADR unless the target contradicts it.

**Notch and window behavior**
- Full-screen apps, an auto-hiding menu bar, Stage Manager and Mission Control: is the panel visible,
  and should it be?
- Is the panel visible in screen sharing and screen recording (`NSWindow.sharingType`)? Could it leak
  a prompt or a file path during a demo?
- Click-through: what exactly is the hit area in each state (collapsed, expanded, animating)?
- What happens when menu bar items overflow into the notch area?
- Reduce Motion, VoiceOver, light and dark menu bars.
- What does "seen" mean for a `finished` alert: hover, click or expand? Does the alert clear if it's
  never seen?

**Multiple displays**
- Clamshell mode, hot-plugging, mirroring, and resolution or arrangement changes.
- The "Displays have separate Spaces" setting.
- Which display shows the UI by default, and how a saved display choice is matched again after a
  reconnect (display IDs aren't guaranteed to stay the same).
- What the pill fallback looks like on external displays and Intel Macs.

**Hook install and uninstall safety** (test each scenario against rule 6 in `CLAUDE.md`)

Hooks install automatically on first launch for each agent Tether detects. A notice then lists exactly
what changed in which file and offers **Undo**. After an undo or uninstall, Tether records it and never
reinstalls automatically for that agent; reinstalling is a manual action in settings.
- The user dismisses the notice or never sees it (asleep, on another display, in a full-screen app).
  Where can they see later what Tether changed, and how do they undo it then?
- Undo runs after the agent has already loaded the hooks, for example a Claude Code session that started
  before the undo. What does that running session do when the hooks are gone or the helper refuses it?
  Is the fail-open path enough?
- Where the "don't reinstall" record is kept (the support folder `~/Library/Application Support/Tether/`)
  and what happens if it's lost: the user deletes the folder, migrates to a new Mac, or the file is
  corrupt. Does Tether reinstall against the user's wishes?
- **Still open:** an agent installed *after* Tether's first launch. Is it auto-installed when it's
  detected, or only installed manually?
- The agent rewrites its own config while Tether is editing it. Who wins, and is anything lost?
- `CLAUDE_CONFIG_DIR`, symlinked dotfiles, read-only files, enterprise managed settings that
  forbid hooks.
- The app is moved, renamed or run from a translocated path (Gatekeeper App Translocation runs a
  quarantined app from a random read-only path), so the installed hook points at a helper that no
  longer exists. Hooks fail open, but how does the user find out that alerts have stopped?
- Two copies of Tether, a downgrade, or an agent upgrade that changes the hook schema.
- Uninstall after the user has edited the file by hand, and after the app has already been deleted.

**Privacy**
- Which payload fields (prompts, tool inputs, file paths) are kept in memory, shown in the UI, or
  written to disk, and for how long.
- Recorded test fixtures: how they're scrubbed of real prompts, paths and usernames before they're
  committed.
- Socket access: other local users, peer UID checks, and what happens to a connection that fails the
  check.
- Log levels and `privacy: .private`. Crash reports. Proof that the app makes no network calls
  except Sparkle.

**Signing and distribution**

The owner has an Apple Developer Program membership, so assume full Developer ID signing,
notarization, Sparkle and a Homebrew cask are all available. Signing can be set up before M10, so that
local builds behave like release builds (for example, for notification permission). The app's bundle ID
is `io.github.jmcconne10.tether` and the helper's is `io.github.jmcconne10.tether.hook`. The app's bundle
ID can't change once released, so question anything that depends on it before the first release.
- Where `tether-hook` lives in the bundle, and how it's signed and notarized with the same Team ID
  under the hardened runtime. Does it need its own entitlements?
- A Sparkle update replaces the helper while an agent is in the middle of a blocking hook call.
- Quarantine, translocation, the Homebrew cask install path, and launch at login (`SMAppService`).
- When signing is set up before M10: which certificate local debug builds use, and whether
  notarization runs in CI from the start.
- Universal binary or Apple silicon only. macOS 26 is the last macOS release that supports Intel Macs,
  so the question still matters, but for a smaller set of Macs. Intel Macs have no notch.

**Adding an agent to the event protocol**
- Does each of the new agent's signals map onto the existing event kinds, or does the plan need a new
  kind? A new kind is a protocol change, and the protocol doc must change first (`docs/protocol.md`,
  or `docs/research.md` §7 until that exists).
- What its native session ID is, how subagents link to their parent, and how the session ends if it
  has no end hook.
- Which states can only be inferred, and how the UI marks a guess so it isn't shown as a fact. What the
  default is for each inferred signal (the Antigravity approval-wait guess is on by default, with
  `attention.confidence: "inferred"`, and a setting turns it off), and how the user dismisses a false alarm.
- Protocol versioning: an old installed helper talking to a newer app, and the reverse.
- Whether its hooks can block for a reply, and its own hook timeout compared with Tether's.
- Its installer, and the recorded fixtures it needs in `Tests/Fixtures/<agent>/`.

**Always check:** fail-open behavior on every path (rule 2), and that nothing blocks the main thread.

## 4. Write docs as decisions settle

Write each item down as soon as it's resolved. Don't batch them up.

- **`GLOSSARY.md`** (repo root, created only when the first term is settled): Tether's domain terms,
  such as *agent*, *product* (App, IDE or CLI), *session*, *attention*, *adapter*, *installer*, *seen*.
  For each term, give one or two sentences on what it is, list the words to avoid under `_Avoid_`, and
  **bold** other glossary terms. Leave out implementation details and general programming terms. When the
  user uses a word that conflicts with the glossary, point it out right away.
- **`docs/adr/NNNN-slug.md`** (numbered in order, with the folder created only when the first ADR is
  needed): only for decisions that are hard to reverse, surprising without context **and** the result of
  a real trade-off. One paragraph covering the context, the decision and the reason is enough. Add
  "Considered options" only when a rejected alternative is worth remembering. Suggest each ADR to the
  user and create it only once they agree.
- **`docs/protocol.md`** is the source of truth for the event protocol, and protocol decisions are
  written there. Until it exists (M2), propose the change to `docs/research.md` §7 instead.
- **`docs/research.md`** holds verified external facts, each with its source and the date it was checked.
- **`CLAUDE.md`**: if a decision changes one of its architecture decisions, show the user the exact
  edit you propose and make it only once they approve.

## 5. Finish

The session is done when the frontier is empty: every branch has been visited, every fact looked up,
and nothing is silently assumed. End with:

1. The decisions made, one line each.
2. The files created or changed.
3. Open research items that still need a fact nobody could verify.

Then stop. Don't start implementing until the user confirms that you both understand the plan the same
way and approves the next milestone.

---
<sub>Adapted from the `grilling`, `domain-modeling` and `grill-with-docs` skills in
[mattpocock/skills](https://github.com/mattpocock/skills) (MIT, © 2026 Matt Pocock); modified by Tether.
See `LICENSE` in this folder.</sub>
