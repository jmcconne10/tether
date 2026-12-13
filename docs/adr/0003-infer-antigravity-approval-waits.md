# Infer Antigravity approval waits, on by default

- **Status:** Accepted. The threshold value is pending the M4 spike.
- **Date:** 2026-12-13

When Antigravity waits for the user to approve a tool call, no hook fires, so Tether can't be told
about it. Alerting on approval waits is one of Tether's core jobs. We decided to **infer the wait with a
heuristic, on by default:** a `PreToolUse` that gets no matching `PostToolUse` (same `toolCall.id`)
within a threshold produces an `attention.permission` event with `attention.confidence: "inferred"`.
The UI labels it as a guess ("probably waiting for approval"), and a setting turns it off. The M4 spike
sets the threshold by measuring real gaps between `PreToolUse` and `PostToolUse` on commands that prompt
and commands that run automatically.

We chose a labeled guess over no signal because an alert that's sometimes wrong, and says so, is more
useful than missing every approval wait. The trade-off is false alarms on slow tools that weren't
waiting at all. The `confidence` field keeps guesses apart from reported signals all the way through
to the UI. `ask_question` is a reported signal (`needsInput`) and doesn't use the threshold.

## Considered options

- **Reported signals only** (originally recommended): never guess. Rejected because Antigravity
  users would get no approval alerts at all.
- **Tether approves through a blocking `PreToolUse`:** accurate, but it changes Antigravity's
  permission behavior. Every matching tool call would ask, even ones the agent's policy would allow
  automatically, and the wait is capped by the 30 s default hook timeout. Kept as a possible opt-in
  experiment later.
- **Reading the transcript or the local language-server API:** both undocumented. Rejected
  under the rule against depending on Antigravity's internals.
- **A heuristic, labeled as inferred, on by default, with a setting to turn it off:** chosen.

Details: [docs/research.md §9](../research.md#9-decisions-from-review-2026-12-13)
