---
name: milestone-wrap
description: Close out a Tether milestone so the next one can start in a fresh session with nothing lost. Checks the milestone's "done when" criteria from docs/research.md §8, moves conclusions out of the conversation into files (research facts, ADRs, proposed CLAUDE.md edits, the plan), updates the CLAUDE.md status and commands, marks the milestone Done in the §8 table, writes a handoff for the next milestone, and lists what's ready to commit. Use when the user types /milestone-wrap, says a milestone is done, asks to "wrap up", or asks whether it's safe to start a new session. Not for starting or resuming a milestone; milestone-start does that.
---

# Milestone wrap (Tether)

Tether is built one milestone per session. When a session ends, the conversation is lost. Anything that
matters has to be in the repo before then. This skill is the checklist for that hand-off. **Don't write
or change app code here**: if something is unfinished, record it, don't fix it.

## 1. Find the milestone

Identify the milestone being wrapped (e.g. M1) and its plan in `.claude/plans/`. Read:
- the milestone's row in `docs/research.md` §8, and its detail section if it has one;
- the plan file;
- `CLAUDE.md`, and `docs/adr/` if it exists.

If there's no plan file, say so. The handoff in step 5 then goes in a new
`.claude/plans/YYYY-MM-DD-<milestone>-handoff.md`.

## 2. Check "done when"

Go through each "done when" criterion for the milestone and mark it **met**, **not met**, or **not
verified**. "Met" needs evidence from this session: a test run, a manual check the user reported, or
output you saw. Without that, mark it "not verified". Don't mark something met because the code
exists. Run the test command if there is one and report the result honestly.

If anything is not met, tell the user before continuing. They decide whether to finish it now or
carry it over in the handoff.

## 3. Move conclusions out of the conversation

Look back through the session for anything a fresh agent would need, and put each item in its home:

| What | Where | Rule |
|---|---|---|
| A verified external fact (agent behavior, a macOS quirk, a payload field) | `docs/research.md`, in the relevant section | Include the source or how it was observed, and the date. Correct facts that turned out wrong instead of adding a contradicting one. |
| A hard-to-reverse decision made through a real trade-off | `docs/adr/NNNN-slug.md` | Same bar and format as `grill-with-docs`. Ask before creating one. |
| A change to an architecture decision or convention | `CLAUDE.md` | **Show the exact edit and make it only after the user approves.** |
| A protocol change | `docs/protocol.md` (or `docs/research.md` §7 until it exists) | Protocol changes go here first, then into code. |
| Plan changes, things tried and abandoned, and why | the plan file | Brief. The "why" saves the next session from retrying a dead end. |
| A new domain term | `GLOSSARY.md` | Only if `grill-with-docs` conventions would add it. |

Leave out anything git history or the code already makes clear.

## 4. Update milestone status and commands

These are routine edits and don't need separate approval, but show them in your summary:
- The milestone's Status cell in the `docs/research.md` §8 table: `Done ([plan](../.claude/plans/<plan file>))`,
  but only if every "done when" criterion is met. Otherwise leave it `In progress` and say why. This table is
  what `/milestone-start` reads to find the next milestone.
- The status line under "How to work in this repo": which milestone is complete and which is next.
- The "Commands" section: the real build, test and run commands, once they exist. Run each one, or say
  it wasn't run.

## 5. Write the handoff

Add a `## Handoff` section at the end of the plan file:
- **State:** one or two sentences on what works now.
- **Open issues:** "done when" items not met or not verified, known bugs, and manual checks the user
  still needs to run.
- **Deferred:** anything intentionally pushed to a later milestone, and which one.
- **Next:** the next session starts with `/milestone-start`, which finds the next milestone from the §8 table
  and reads this handoff. Also add a short **starter prompt** as a fallback, ready to paste into a fresh
  session: it names the milestone, the files to read first (`CLAUDE.md`, the §8 row, relevant ADRs, this
  handoff), asks for a plan saved to `.claude/plans/` before any code, and says to work on a new branch.

## 6. Stop

List the files changed and what's ready to commit, with a suggested commit message. **Don't commit
unless the user asks.** End by telling the user whether it's safe to start a fresh session. If
anything from step 2 or 3 is still unresolved, it isn't safe yet, and you say what's missing.
