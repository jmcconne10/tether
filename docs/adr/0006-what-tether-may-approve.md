# What Tether may approve for the user

- **Status:** Accepted
- **Date:** 2026-12-20

From M9, a click in the notch can let Claude Code run a command, so a mistake in Tether can do real damage. We decided that
**Tether only passes on a decision the user made about a request they could read in full, and never grants more than that
request or a rule shown on screen**:

- The whole tool input is shown, every field, with invisible and text-reordering characters escaped. Allow and Always stay
  disabled until it has all been on screen. A request too long to review (20,000 characters) gets no buttons.
- "Always" returns only the allow *rules* Claude suggested, unchanged, and shows them. Claude also suggests mode changes
  (`acceptEdits`) and extra folders, sometimes as the only suggestion. Those allow far more than the request on screen, so
  Tether leaves them to the terminal.
- Buttons ignore clicks for 0.5 s after they appear or move, because the list opens under the pointer.
- Notifications get no buttons: their text never includes the command, so it would mean approving blind.
- No answer is always safe. If Tether quits, hangs, times out or can't show a request, the agent's own prompt decides.
- Tether never decides by itself: no auto-approve, no remembered answers of its own. Rules live in the agent's settings.

The cost is that some requests (most file edits, for example) offer only Allow Once and Deny.

## Considered options

- **Always returns every suggestion,** like the terminal's second option. Rejected: one click on a `touch` would switch the
  session to accepting all edits.
- **Tether keeps its own allow list.** Rejected: a second, hidden permission system that the agent's settings don't show.
- **Rules only, shown in full:** chosen.

Details: [M9 plan](../../.claude/plans/2026-12-20-m9-permission-replies.md), decisions 4 to 7.
