---
name: milestone-start
description: Start or resume Tether's next milestone in a fresh session. Reads the Status column of the milestone table in docs/research.md §8. If a milestone is "In progress", it works out where that milestone stands (its plan's Progress section, the branch's commits, uncommitted changes, a test run) and continues from the next step. Otherwise it picks the first "Not started" milestone, reads the previous milestone's Handoff, checks that the previous branch is merged, creates the new branch and writes a plan for approval. Use when the user types /milestone-start, asks "what's next?", "where are we?", or wants to start or resume a milestone. Not for closing a milestone; milestone-wrap does that.
---

# Milestone start (Tether)

Tether is built one milestone per session, and conversations don't carry over. This skill rebuilds the
context from the repo alone. **The single source of milestone status is the Status column in the
`docs/research.md` §8 table**: `Done (plan link)`, `In progress (plan link)` or `Not started`.

## 1. Find out where things stand

1. Read the §8 table. If its Status column and the status line in `CLAUDE.md` ("How to work in this repo")
   disagree, the table wins: say so and fix the CLAUDE.md line.
2. Run `git status`, `git branch --show-current` and `git log --oneline -10`, and list branches that aren't
   merged into `main` (`git branch --no-merged main`).
3. Decide which case applies and **tell the user in one or two lines** before doing anything else:
   - **A milestone is In progress** → step 2 (resume).
   - **None is in progress** → step 3 (start the first Not started one).
   - **More than one is In progress, or the table looks wrong** → stop and ask the user which is right.

## 2. Resume an in-progress milestone

There's no Handoff yet: milestone-wrap writes that at the end. Work out the current position from:
- the milestone's plan (linked in the table): its Steps, its **Progress** section, any manual
  verification table and its results;
- the milestone branch: check it out if you aren't on it (ask first if there are uncommitted changes on
  the current branch), and read its commits since it left `main` (`git log --oneline main..HEAD`);
- uncommitted changes (`git status`, `git diff --stat`): finish or report them, never discard them;
- a fresh run of the test command from `CLAUDE.md`, reported honestly.

Then report in a few lines: the steps done, the step in progress or next, and anything that contradicts the
plan (a commit the Progress section doesn't mention, failing tests, a skipped step). If the evidence is
unclear, ask the user rather than guess. Otherwise the plan is already approved, so per `CLAUDE.md` continue
from the next step without asking again, and keep the plan's Progress section up to date after each step.

## 3. Start the next milestone

1. **Read first:** `CLAUDE.md`; the milestone's §8 row (and any "in detail" section); `docs/research.md` §9;
   `docs/protocol.md`; `docs/adr/`; `GLOSSARY.md` if it exists; and the **Handoff** section of the previous
   milestone's plan, especially its Open issues and Deferred items that name this milestone.
2. **Previous branch:** if the previous milestone's branch isn't merged into `main`, say so and ask before
   merging. Don't push unless asked.
3. **Branch:** create `m<N>-<short-slug>` off `main`.
4. **Status:** set the milestone's Status cell to `In progress ([plan](../.claude/plans/<plan file>))` and
   update the CLAUDE.md status line to match.
5. **Plan:** write `.claude/plans/YYYY-MM-DD-m<N>-<slug>.md` in the same shape as earlier plans: Goal with the
   "done when" criteria, Out of scope, Key decisions, Files, Steps, and Open questions. Fold in every handoff
   item addressed to this milestone, or say why one is skipped. Include an empty **Progress** section.
6. **Stop for approval.** Give the user a short summary of the plan. If there are open questions, ask them
   **one at a time**. Write no code until the plan is approved. Suggest `/grill-with-docs` if the milestone
   carries hard-to-reverse decisions.

## Rules

- Never mark a milestone Done here; milestone-wrap does that after checking "done when".
- Don't write app code before the plan is approved (step 3), and don't redo steps the evidence shows are
  finished (step 2).
- Commit the status and plan changes with the first step's work, or on their own if the user asks.
