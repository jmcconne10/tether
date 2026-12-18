# Infer Antigravity approval waits, on by default

- **Status:** Accepted. Threshold set from the M4 spike (2026-12-18).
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

## Threshold (M4 spike, 2026-12-18)

Measured in the App, IDE and CLI ([research §4.2](../research.md#42-google-antigravity), "Verified in the M4 spike"):

- PreToolUse fires **before** the approval prompt, and nothing else arrives from that conversation until the user acts
  (22.5 s and 22.6 s for approvals after a count of 20). A **deny** sends no PostToolUse; the next event is PostInvocation.
- Tools that run without a prompt finish in 20 ms to 5 s. A slow command goes **async** after
  `toolCall.args.WaitMsBeforeAsync` (5000 or 10000 ms seen), and Antigravity then calls the model again while it keeps running:
  PostInvocation and the next PreInvocation arrive at about `WaitMsBeforeAsync` + 0.1 s, and `Stop` (fullyIdle false) only
  1.7-3.5 s later. *(Corrected in M5, 2026-12-18, from the M4 App and IDE timelines: the first version of this ADR said
  Stop arrived at `WaitMsBeforeAsync`. The rule below is unchanged, but it only works because every PreInvocation counts
  as an event; see [the decisions register](../antigravity-decisions.md), B1 and C2.)*

**Rule:** a PreToolUse (other than `ask_question`) followed by **no event at all in the same conversation** for
`WaitMsBeforeAsync` + 1 s becomes `attention.permission` with `confidence: "inferred"`. When the arg is missing or not a
number (other tools, future versions), use 10 s + 1 s. Any later event in the conversation clears it. The arg is
undocumented and tool-specific, so it's only a hint with a fallback, never required.

**Why not a fixed, shorter threshold:** a fixed 6 s alerts sooner but false-alarms on every command taking 6-10 s
(commands run outside the sandbox without a prompt took up to 5 s). The chosen rule alerts 6-11 s after the prompt
appears, with almost no false alarms. Decided by the owner (option A of two).
