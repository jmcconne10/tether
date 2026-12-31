# M11: Phone alerts through ntfy

Branch: `m11-phone-alerts` (off `main`).

**Status: parked 2026-12-31.** Approved 2026-12-24, stopped during step 1. Read "Parked" below before resuming.

## Parked (2026-12-31)

**Why.** The owner decided the milestone wasn't going well. They're pausing all Tether development while they wait
for feedback on 0.1.5 from users. Phone alerts aren't a promised feature, and nobody outside the project has asked for
them yet. Feedback should decide whether they come back.

**Where it stopped.** In step 1 (prove it with `curl`), waiting on the owner's report of which test alerts reached the
phone and how fast. No Swift was written and nothing was released. All of M11 is in three uncommitted changes on
`m11-phone-alerts`: this file, the M11 row in the `docs/research.md` §8 table, and the "Milestone skill settings"
section of `CLAUDE.md`, which isn't about M11 and is worth keeping either way. The branch was cut before 0.1.5 and
is behind `main`.

**What we learned** (details in Progress below):
- **The ntfy approach is allowed and cheap.** The terms (updated 2026-12-13) don't forbid it. Posting is a single
  `https` POST of JSON to the server root, about 0.13 s, with no SDK and no account. Limits: 250 messages a day per IP,
  and 60 requests per 5 minutes. A 429 comes with `Retry-After` when the server knows the wait.
- **Privacy is weaker than macOS notifications.** Anyone who knows the topic name can read it. ntfy.sh caches messages
  for 12 hours, passes them through Firebase and keeps request URLs (topic names included) in logs for up to 60 days,
  but not message bodies. So post to the root, never to `/<topic>`, and keep alert text to project, state and agent.
- **Branding:** we can't use ntfy's name or logo "in connection with" Tether without written consent. Plain
  "works with ntfy" wording is the safest, and asking first is better.
- **Setup is where it hurts.** Scanning a QR code of an `ntfy://` link didn't subscribe the owner's phone. Typing the
  32-character topic by hand did. That makes setup fiddly for exactly the people who would want the feature.
- **iOS can't take an alert back.** ntfy can't update or clear a notification on iOS (ntfy issue 2379, open), so a
  phone alert stays up after the user deals with it at the Mac.
- **The design itself still looks right**, and nothing above disproved it: hold the alert until the user has been away
  for their chosen time (decision 5), keep the queue separate from ntfy, and never read from the topic.

**Open questions for whoever resumes:**
1. Do users want this at all? Look for phone or remote alert requests in the feedback first.
2. Did the four test alerts arrive while the phone was locked, and how late? Not recorded.
3. Which phone was used for the QR test, and does an `https://ntfy.sh/<topic>` QR code (a web link, not `ntfy://`) work better?
4. Given the setup pain, is our own iPhone app over CloudKit (out of scope above) a better route than ntfy?

**How to resume:** rebase or recreate the branch on `main`, re-read ntfy's terms and issue 2379 (both may have changed),
answer questions 2 and 3, then carry on from step 1's last Progress entry. The step 1 stop rule still applies.

## Goal

When an agent needs the user and they've left the Mac, their phone tells them. It's off by default, costs the project
nothing, and needs no Tether server or Tether phone app: Tether posts to a topic on [ntfy](https://ntfy.sh), and the
user's phone gets it through ntfy's own iOS or Android app.

**Done when:**
1. With phone alerts set up, the user leaves the Mac, an agent needs them or finishes, and a real phone shows it.
2. An alert that arrives just before the user leaves still reaches the phone.
3. Nothing is sent while the user is at the Mac, or if the wait was dealt with before they left.
4. The phone shows project, state and agent only, or no project name if the user hides it.
5. With phone alerts off (the default), Tether makes no network calls except update checks.
6. No network, a refused message or a rate limit never delays an agent or the other alerts, and the menu says what's wrong.
7. Logic tests pass and the app builds.

## Out of scope

- **Answering from the phone.** Anyone able to forge a reply could approve commands on the Mac. It needs its own design and ADR.
- Protected topics (access tokens, which would need the Keychain), and other services such as Pushover.
- Our own iPhone app over CloudKit. Reconsider if people use this and find ntfy's setup too fiddly.
- Alerts while the Mac is asleep: Tether can't run then.

## What we know about ntfy (docs read 2026-12-24)

- Publish by POSTing JSON to the server root: `topic`, `title`, `message`, `priority` (1-5), `sequence_id`.
- Topic names: letters, digits, `_` and `-`, up to 64 characters. On the public server a topic has no password, so
  whoever knows the name can read it and post to it.
- Free on ntfy.sh: 250 messages a day per visitor, identified by IP address, so people on one network share it. No SLA.
- The FAQ explicitly allows use in apps, free, "as long as you don't abuse it".
- The server caches messages for 12 hours by default. ntfy.sh also passes them through Firebase. The pages read
  describe no end-to-end encryption.
- Self-hosting works. For prompt iOS delivery the server needs `upstream-base-url: "https://ntfy.sh"`, which sends only
  a message ID and a hash of the topic URL upstream.

**Not confirmed; step 1 settles these:** whether iOS opens `ntfy://` links (the docs describe them for Android); whether
iOS removes a notification on ntfy's "clear" (documented for web and Android only); the exact rate-limit response
(429 and `Retry-After` came from a summary); and ntfy.sh's terms page, which hasn't been read.

## Key decisions

1. **Each user brings their own topic; nothing goes through us.** No credentials ship in the app. The default server is
   `https://ntfy.sh`, and the user can enter their own. Only `https` is accepted.
2. **Off by default, and setup says what leaves the Mac:** the text of each alert goes to the chosen server, which can
   read it.
3. **The topic name is the password.** Tether generates `tether-` plus 32 random characters from the system's secure
   generator (over 128 bits). The user can't pick a guessable one. "New Topic" replaces a leaked one. It's never logged.
4. **Text is project, state and agent only,** like macOS notifications (M7). Never prompts, commands, paths or error text. A
   "Include Project Name" setting, on by default, covers sensitive names.
5. **Phone alerts wait until the user is away; they aren't decided at the moment of the alert.** `AlertPolicy` decides
   once, on arrival. If the phone did the same, an agent finishing 10 s after the user stood up would never reach it,
   because they'd still count as present. So Tether holds the alert and sends it when all of these are true:
   - there's been no input anywhere on the Mac for the **away time** (`UserPresence.secondsSinceInput`), which the user
     picks: 1 (default), 2, 5, 10 or 15 minutes;
   - the session is still in the state that alerted, so not answered, seen or gone;
   - the alert is younger than the away time plus 10 minutes, so leaving for lunch doesn't deliver the whole morning. A
     fixed 10 minutes would mean a 10 or 15 minute away time could never send anything.

   A newer alert for a session replaces the held one, and each alert is sent at most once. Holding also filters out
   Antigravity guesses that clear within the away time. A changed away time applies to alerts already held. Muted agents never reach the phone. Sounds and macOS notifications
   keep their current rules, including their own fixed 60 s (`AlertPolicy.awayAfter`).
6. **Sending is separate and best effort.** It runs off the main thread, with a 10 s timeout. A network failure is
   retried at the next check until the alert expires. On a rate limit, Tether pauses for the time given, or 15 minutes.
   Other refusals aren't retried. The menu shows the last problem.
7. **No SDK.** `URLSession` with an ephemeral configuration, and Core Image for the QR code. No new packages.

## Files

TetherCore (test-first with the `tdd` skill), new folder `Phone/`:
- `PhoneAlertQueue.swift`: decision 5, as a value type given the time, idle seconds and current sessions.
- `NtfyMessage.swift`: request body, topic generation, server URL checks, and response → sent, retry, pause or refused.

App (`Tether/Tether/`, checked by hand):
- `Phone/PhoneAlerts.swift`: settings, the 5 s check (running only while something is held) and sending.
- `Phone/PhoneSetupWindow.swift`: QR code, topic, server, away time, project-name setting, Send Test. Uses `level = .floating` and
  `orderFrontRegardless()` (CLAUDE.md §7).
- `Alerts/AlertController.swift`: pass every alert to `PhoneAlerts` *before* the "is the user looking" check.
- `TetherApp.swift`: "Phone Alerts…" in the Alerts menu, and the problem line in the main menu, where it gets noticed.

Docs: `docs/adr/0008-phone-alerts-through-ntfy.md`, `docs/protocol.md` §3, `docs/research.md` §8, README (setup and
**Privacy**, which now says the only network calls are update checks), and the privacy and alert rules in `CLAUDE.md`.

## Steps

1. **Prove it with `curl` before writing Swift.** Add the M11 row to the §8 table. Read ntfy.sh's terms. With a throwaway
   topic, post Tether-like messages to the owner's phone and settle the open points above. Time delivery with the phone
   locked. *Stop and rethink if the terms forbid this or locked-phone delivery is unreliable.*
2. **`NtfyMessage`,** test-first: exact JSON, no project name when hidden, "Failed" instead of the agent's error text,
   guesses labeled "Probably", topic format, `http` refused, and each kind of response.
3. **`PhoneAlertQueue`,** test-first: present then leaves, already away, answered before leaving, seen, session ended,
   replaced, expired, every away time (15 minutes must still send), away time changed while holding, sent only once, muted, retry, pause.
4. **Sending and wiring,** with a temporary topic. Manual check: done-when 1 to 3.
5. **Setup window and menu.** The QR code holds whatever step 1 shows works on both platforms; otherwise the window shows
   the topic with a Copy button and typed steps. Manual check: set up a phone from scratch using only the window.
6. **Failure checks:** Wi-Fi off, a wrong server, a simulated rate limit. Then confirm no app connections with the feature
   off (`lsof -i`, as in M10).
7. **Docs and ADR,** then `/milestone-wrap`. Release as 0.2.0 when the owner says so.

## Manual checks (owner)

1. Step 1: install ntfy on a phone, subscribe to the test topic, report what arrives and how fast.
2. Step 4: leave the Mac just after sending a prompt, then again after answering a permission request.
3. Step 5: set up from scratch.

An Android phone is needed to check that side. Without one, the README says it's untested.

## Risks

- **ntfy.sh is one free service run by others.** If it changes its terms or limits, users can point Tether at their own
  server. The queue doesn't depend on ntfy, so another service could be added.
- **A leaked topic** lets someone read project names and send fake alerts. It can't control Tether, which never reads from
  the topic.
- **The away time is also the delay** before the phone buzzes. One minute may still buzz a phone beside someone who is only
  reading; they can pick a longer time.

## Progress

- 2026-12-24: plan written. The owner asked for a configurable away time (decision 5). Approved.
- 2026-12-24: step 1 started: branch created, M11 row added to §8.
- 2026-12-24: step 1, desk part. ntfy's terms (updated 2026-12-13) don't forbid this use. They ban getting around rate
  limits, bar using ntfy's name or logo "in connection with any product or service" without written consent (so say
  "works with ntfy" plainly, no logo, and consider asking), and promise best-effort delivery only. Server logs keep
  request URLs, including topic names, for up to 60 days, but not message bodies: post JSON to the root so Tether's own
  requests keep the topic out of the URL. A test post returned 200 with `ratelimit` headers (250 messages per 86400 s,
  60 requests per 300 s). The config docs confirm 429, with `Retry-After` when the wait is known. iOS doesn't appear to
  support updating or clearing notifications (ntfy issue 2379 is open), so don't rely on taking a phone alert back.
  Next: the owner's phone test (QR link, delivery while locked).
- 2026-12-24: scanning a QR code of `ntfy://ntfy.sh/<topic>?display=Tether` didn't work on the owner's phone (model not
  yet noted); typing the topic did. Four test alerts sent 07:32:40 to 07:34:45, all accepted (200, about 0.13 s each),
  the last reusing the first one's `sequence_id`. Next: the owner's report of what arrived and when.
- 2026-12-31: **parked** by the owner before that report came in. See "Parked" at the top.
