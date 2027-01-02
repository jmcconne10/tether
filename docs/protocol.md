# Tether event protocol, version 1

This is the source of truth for how hook events reach Tether and how they're normalized. It replaces
`docs/research.md` §7 (moved here in M2). Agent facts behind the mappings are in `docs/research.md` §4.

Data flow:

```
agent hook ─stdin JSON─▶ tether-hook (Tether.app/Contents/Helpers)
           ─envelope─▶ Unix socket ─▶ HookPipeline ─▶ <Agent>Adapter ─TetherEvent─▶ SessionStore ─▶ UI
```

There are two layers:
- The **envelope** is what `tether-hook` sends, with the raw agent payload untouched.
- The **TetherEvent** is the normalized form that adapters produce and the rest of the app consumes.

Third-party agents can also send TetherEvents directly (`"payload_format": "tether"`), which skips the adapter.
That's how new agents can be added without changing Tether. *(Not implemented yet: planned with the public
protocol, after M10. The app currently drops `tether`-format envelopes.)*

## 1. Envelope (helper → app)

```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "$id": "https://github.com/jmcconne10/tether/schemas/envelope-v1.json",
  "title": "Tether hook envelope v1",
  "type": "object",
  "required": ["v", "agent", "received_at", "payload"],
  "additionalProperties": false,
  "properties": {
    "v": { "const": 1 },
    "agent": { "type": "string", "pattern": "^[a-z0-9-]+$", "examples": ["claude-code", "antigravity"] },
    "payload_format": { "enum": ["native", "tether"], "default": "native" },
    "hook_event": {
      "type": "string", "pattern": "^[A-Za-z0-9_]{1,64}$",
      "description": "The hook command's `--event <name>`, reduced to letters, digits and underscores. For agents whose payload may not name the event (Antigravity before 2.38). Passed through, not interpreted, by the helper."
    },
    "received_at": { "type": "string", "format": "date-time" },
    "host": {
      "type": "object",
      "properties": {
        "hook_pid": { "type": "integer" },
        "process_chain": {
          "type": "array",
          "description": "Ancestors of the hook process, nearest first, capped at ~12.",
          "items": {
            "type": "object",
            "required": ["pid", "name"],
            "properties": {
              "pid": { "type": "integer" },
              "name": { "type": "string" },
              "bundle_id": { "type": "string" },
              "flags": {
                "type": "array", "items": { "type": "string" }, "maxItems": 32,
                "description": "Option names from the process's argv (e.g. -p, --model), never their values, which can hold the prompt."
              }
            }
          }
        },
        "tty": { "type": "string", "description": "Controlling terminal of the nearest ancestor that has one, e.g. /dev/ttys004." },
        "env": {
          "type": "object",
          "description": "Allow-listed variables only, never the full environment. Currently just CLAUDE_PROJECT_DIR.",
          "additionalProperties": { "type": "string" }
        }
      }
    },
    "payload": { "type": "object", "description": "The agent's stdin JSON, unmodified (or a TetherEvent if payload_format is tether)." }
  }
}
```

**Limits.** A payload may be up to 4 MiB and nest up to 128 levels deep. Anything bigger or deeper is dropped, by the helper
and again by the app, because parsing very deep JSON would overflow the stack and crash.

**End of message.** A message ends when the sender closes, or at a NUL byte (`0x00`, which JSON never contains raw). The NUL
means the hook is waiting for an answer on the same connection (`tether-hook … --wait`, §3). The app closes the
connection at once if it won't answer.

**Bare payloads.** A message that isn't an envelope (no `v` and `agent` keys) is treated as a native
`claude-code` payload with no `host`. That keeps the hand test `echo '{"hook_event_name":"Stop",…}' | nc -U …`
working. Sessions from bare payloads have no known PID, so only the idle timeout cleans them up.

**Agent PID.** `host.process_chain` lists the hook's ancestors, nearest first. Agents run hooks through a shell,
so the agent's PID is the **first entry whose `name` isn't a shell** (`sh`, `bash`, `zsh`, `dash`, `fish`).
`SessionStore` uses it for the liveness check.

## 2. TetherEvent (normalized)

```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "$id": "https://github.com/jmcconne10/tether/schemas/event-v1.json",
  "title": "TetherEvent v1",
  "type": "object",
  "required": ["v", "id", "time", "agent", "session", "kind"],
  "properties": {
    "v": { "const": 1 },
    "id": { "type": "string", "format": "uuid" },
    "time": { "type": "string", "format": "date-time" },
    "agent": { "type": "string", "pattern": "^[a-z0-9-]+$" },
    "product": { "type": "string", "description": "Optional sub-product, e.g. antigravity-app | antigravity-ide | antigravity-cli." },
    "session": {
      "type": "object",
      "required": ["id"],
      "properties": {
        "id": { "type": "string", "description": "Agent-native session id (Claude session_id, Antigravity conversationId)." },
        "parent_id": { "type": "string", "description": "Root/parent session for subagents (Antigravity rootConversationId)." },
        "subagent_id": { "type": "string", "description": "Claude agent_id when the event comes from inside a subagent." },
        "cwd": { "type": "string" },
        "workspace_paths": { "type": "array", "items": { "type": "string" } },
        "transcript_path": { "type": "string" },
        "title": { "type": "string" },
        "interactive": { "type": "boolean", "default": true }
      }
    },
    "kind": {
      "enum": [
        "session.started", "turn.started", "tool.started", "tool.finished",
        "attention.permission", "attention.input",
        "turn.finished", "turn.interrupted", "turn.failed", "session.ended"
      ]
    },
    "tool": {
      "type": "object",
      "properties": {
        "name": { "type": "string" },
        "id": { "type": "string" },
        "summary": { "type": "string", "maxLength": 200, "description": "Short human-readable input, e.g. the command or file name." },
        "error": { "type": "string" },
        "infer_approval_after_ms": {
          "type": "integer", "minimum": 0,
          "description": "On tool.started, for agents with no approval hook: after this many ms with no other event in the session, the app infers attention.permission with confidence inferred (ADR 0003). Set by the Antigravity adapter."
        }
      }
    },
    "attention": {
      "type": "object",
      "properties": {
        "reason": { "enum": ["permission", "question", "idle", "elicitation", "other"] },
        "message": { "type": "string" },
        "confidence": { "enum": ["reported", "inferred"], "description": "inferred = heuristic (e.g. Antigravity approval wait); UI must show it as such." }
      }
    },
    "outcome": {
      "type": "object",
      "properties": {
        "reason": { "type": "string", "description": "Agent's own reason, e.g. USER_CANCELED, prompt_input_exit." },
        "error": { "type": "string" },
        "background_work": { "type": "boolean", "description": "true if the agent stopped but background tasks still run (Antigravity fullyIdle=false)." }
      }
    },
    "request": {
      "type": "object",
      "description": "Present when the hook is waiting for a decision.",
      "required": ["id", "options", "detail"],
      "properties": {
        "id": { "type": "string" },
        "options": { "type": "array", "items": { "enum": ["allow", "allow_always", "deny"] } },
        "expires_at": { "type": "string", "format": "date-time" },
        "detail": { "type": "string", "description": "The whole request as text, with invisible characters escaped." },
        "always": {
          "type": "array",
          "description": "The rules allow_always saves, grouped by where they're saved.",
          "items": {
            "type": "object",
            "required": ["scope", "rules"],
            "properties": {
              "scope": { "type": "string", "description": "In words, e.g. this project." },
              "rules": { "type": "array", "items": { "type": "string" }, "description": "e.g. Bash(npm test)." }
            }
          }
        }
      }
    },
    "tool_input": { "type": "object", "description": "The tool's input, on permission requests and finished tools. Tells which open request a finished tool belongs to. Never logged." },
    "host": { "$ref": "envelope-v1.json#/properties/host" },
    "raw": { "type": "object", "description": "Original payload, kept for debugging; never logged above debug level." }
  }
}
```

## 3. Decision (app → helper), and session state

A decision is `allow`, `allow_always` or `deny`. The adapter renders it into the agent's own output format, and the app writes
that to the connection the request came in on and closes it. Closing without writing means "no decision", so the agent's
native prompt decides. The connection is the request's identity: nothing is matched by tool or session.

**Life of a request** (M9). While one is open, its session needs permission, whatever other tools report. It ends when:
- the user answers in Tether (the session is then *working* at once);
- its hook goes away (Esc in the terminal, or Claude's own timeout);
- a `tool.finished` with the same tool name and `tool_input` arrives: the user said yes in the terminal, which leaves the
  hook running. Until the tool ends the buttons can stay, and pressing one does nothing;
- the turn ends without `background_work`, a new turn starts, or the session goes away;
- 570 s pass, or the user turns off "Approve from Notch" or the notch. The session keeps needing permission.

Timeouts, shortest first: 2 s for the app to pick a request up, 570 s in the app, 590 s in the helper, 600 s in the hook entry.

Session states and transitions (derived in `SessionStore`):

| Event kind | → State | Alert? |
|---|---|---|
| `session.started` | `idle` | no |
| `turn.started`, `tool.started`, `tool.finished` | `working` | no (clears earlier alerts) |
| `attention.permission` | `needsPermission`, except with no `tool` while `needsInput` (no change) | **yes** |
| *(app)* silence past `tool.infer_approval_after_ms` | `needsPermission`, marked as a guess (`attention.confidence: inferred`); any later event in the session cancels or clears it; off when the setting is | **yes**, labeled "probably waiting for approval" |
| `attention.input` | `needsInput` | **yes**, except reason `idle` while `finished` or `idle` (no change) |
| `turn.finished` | `finished` (until seen or dismissed, then `idle`); stays `working` if `background_work` | **yes**, unless `background_work` |
| `turn.interrupted` | `idle` | no (the user did it) |
| `turn.failed` | `finished` with error (`outcome.error`, else `outcome.reason`) | **yes** |
| `session.ended`, dead process, idle timeout | removed | no |

Why `idle` input is special: Claude's `idle_prompt` notification arrives about 60 s after a turn ends and means
"waiting for your next prompt", which is what `finished` already says. Without the exception, a turn you
marked as seen would come back as *needs input* a minute later.

**Alert delivery** (M7). `SessionStore.apply` and `fireDueApprovalWaits` return an `AttentionAlert` for each row whose
state they changed into `needsPermission`, `needsInput` or `finished`. Rows are compared after subagent roll-up, so
repeated hooks for one wait alert once, and a subagent's question alerts as its root. Marking as seen, cleanup and turning
the guess off never alert. `AlertPolicy` then decides between a sound, a notification, both or neither:
- Neither if the agent's alerts are off, or if the user is **looking at the session**: the frontmost app's PID is in the
  session's `host.process_chain` and there was input within the last 60 s. In Terminal and iTerm2, if Automation is already
  allowed, the selected tab or pane must also have the session's `host.tty` (M8). Elsewhere it works per app, not per tab or window. A
  session with no known host always alerts.
- At most one sound per 2 s across all sessions, unless the new alert is more urgent. Notifications aren't limited.

**Cleanup** (`SessionStore.sweep`, run every 15 s):
- PID known and dead (`kill(pid, 0)` fails with anything but `EPERM`) → removed.
- PID known and alive → kept, however long it's been quiet.
- No PID → removed after 1 hour without events.

Per agent (`CleanupPolicy`): **Antigravity** has no session-end hook and the App's agent process (`language_server`)
outlives every conversation, so a live PID doesn't keep its sessions: they're removed after 1 hour without events either
way (a dead PID still removes them at once). Cancelling an Antigravity turn sends no hook, so a session still *working*
after **10 minutes** without events goes back to `idle`. Claude Code keeps the rules above.

**Subagent roll-up.** A session whose `parent_id` names a known session isn't listed on its own: it's folded into the
root's row. The row shows a subagent's `needsPermission` or `needsInput` when that needs the user more than the root's
own state; a subagent finishing never alerts by itself. A root that stopped with `background_work` is `finished` once
every subagent has ended its turn (the Antigravity App's last parent `Stop` can stay `fullyIdle: false`). Marking a
root as seen marks its subagents too.

## 4. Adapter mappings

**Claude Code → TetherEvent**

| Claude hook | TetherEvent |
|---|---|
| `SessionStart` | `session.started` |
| `UserPromptSubmit` | `turn.started` |
| `PreToolUse` / `PostToolUse` / `PostToolUseFailure` | `tool.started` / `tool.finished` (with `tool.error`) |
| `PreToolUse` / `PermissionRequest` with `tool_name: AskUserQuestion` | `attention.input` (reason `question`) |
| `PermissionRequest` | `attention.permission`, with a `request` (reply rendered as `hookSpecificOutput.decision`) unless the tool is `ExitPlanMode` or the input is longer than 20,000 characters. `allow_always` is left out if the rules would take the text past that |
| `Notification` `permission_prompt` | `attention.permission` (same state as `PermissionRequest`, so no "pending" tracking is needed) |
| `Notification` `idle_prompt` / `agent_needs_input` / `elicitation_dialog` | `attention.input` |
| `Stop` | `turn.finished` (`background_work` if `background_tasks` has anything but `shell` tasks) |
| `StopFailure` | `turn.failed` |
| `Interrupt` | `turn.interrupted` |
| `SubagentStart` / `SubagentStop` | **ignored** (see below) |
| `SessionEnd` | `session.ended` |
| anything else | ignored |

**Every Claude event:** `session.interactive` is `false` when the agent process (`host.process_chain`'s first
non-shell entry) has the `-p` or `--print` flag, and is otherwise left out (default `true`). `SessionStore` drops
non-interactive events, so headless runs never show a session or alert (CLAUDE.md decision 2).

**`allow_always`** is offered only for `permission_suggestions` entries of type `addRules` with behavior `allow`, and returns
exactly those entries in `updatedPermissions` ([ADR 0006](adr/0006-what-tether-may-approve.md)). `deny` sends a message and
doesn't interrupt the turn.

Claude notes, from recorded payloads (Claude Code 2.1.345, Dec 2026):
- Subagent events are ignored because Claude Code sends an internal `SubagentStop` (empty `agent_type`, no
  matching `SubagentStart`) about a second **after** every `Stop`. Mapping it to `tool.finished` would wipe the
  *finished* alert. Real subagents run inside the parent's `Agent` tool, whose `PreToolUse`/`PostToolUse` already
  mark the session as working. Events from inside a subagent carry `agent_id` and keep the parent's `session_id`.
- A permission prompt sends `PermissionRequest` right after `PreToolUse`, then `Notification`
  `permission_prompt` about 6 s later if it's still unanswered. Approving it leads to `PostToolUse`.
- `idle_prompt` arrives 60 s after `Stop` when nothing is typed.
- `auto` permission mode (`permission_mode: "auto"`) rarely prompts, so those sessions may never need permission.
- `AskUserQuestion` goes through the permission flow: `PreToolUse`, then `PermissionRequest` (both with
  `tool_name: "AskUserQuestion"`), then a generic `Notification` `permission_prompt` ("Claude needs your
  permission", no tool) about 6 s later. The user is being asked a question, so Tether shows *needs input* and
  doesn't let that tool-less notification turn it into *needs permission*.
- `Interrupt` (Esc) carries `source: "user"`, `reason: "stop"`, `via: "terminal"`.
- `PostToolUseFailure` carries `error` and `is_interrupt`.
- `Stop` carries `background_tasks`, an array of `{id, type, status, description, …}`. Types seen: `shell` (a background
  command) and `subagent`. A `subagent`, or a type Tether doesn't know, sets `outcome.background_work`. A `shell` task
  doesn't: it's often a server or watcher that never ends, and the session would show *working* for good (found
  2026-12-19). When a background task ends, Claude starts another turn by itself and sends another `Stop`, so a long
  background command can alert twice.
- `StopFailure` (API errors) hasn't been observed; its fixture is built from the hooks docs.

**Antigravity → TetherEvent** *(validated in the M4 spike, Dec 2026: App 2.41.3, IDE 2.10.0, CLI 1.6.0; fixtures in
`Fixtures/antigravity/`)*

The hook command passes the event name (`tether-hook antigravity --event <name>`) because App versions before 2.38 send
no `hookEventName`. The adapter uses the payload's `hookEventName` when present and the envelope's `hook_event`
(§1) otherwise.

| Antigravity hook | TetherEvent |
|---|---|
| `SessionStart` | `session.started` (new conversations only: resuming one sends none, so any event can create the session) |
| `PreInvocation` (every model call; `invocationNum` 0 is the first of a turn) | `turn.started`, i.e. *working*. Later calls count too: they're what cancels the approval guess when a command goes async (below). Also sent when a subagent's message wakes its parent. |
| `PostInvocation` | ignored (not hooked: a PreInvocation or Stop always follows within ~30 ms) |
| `PreToolUse` with `toolCall.name == "ask_question"` | `attention.input` (`confidence: reported`) |
| `PreToolUse` (other) | `tool.started`. If nothing else arrives in that conversation for `args.WaitMsBeforeAsync` + 1 s (10 s + 1 s when the arg is missing), the app emits `attention.permission` with `confidence: inferred` ([ADR 0003](adr/0003-infer-antigravity-approval-waits.md)) |
| `PostToolUse` | `tool.finished` (with `tool.error` when `error` isn't empty); clears an inferred approval wait |
| `Stop` with `fullyIdle: true` | `turn.finished` |
| `Stop` with `fullyIdle: false` | `turn.finished` with `background_work: true` (no alert yet; a later `Stop` with `fullyIdle: true` follows) |
| `Stop` with `terminationReason: USER_CANCELED` | `turn.interrupted` (documented, never observed: cancel sends no hook at all) |
| `Stop` with `terminationReason: ERROR` | `turn.failed` (documented, never observed) |
| *(no hook)* | `session.ended` via idle timeout |

`session.parent_id = rootConversationId` when it differs from `conversationId`. Subagent conversations roll up
into their root in the UI.

Antigravity notes, from recorded payloads:
- **Deny sends no `PostToolUse`.** After a denied tool the next event is `PostInvocation`, then `Stop`. Any later event in
  the conversation clears a pending tool and its inferred approval wait.
- **Slow commands go async.** At `WaitMsBeforeAsync` the agent calls the model again while the command runs: `PostInvocation`
  and `PreInvocation` arrive at about +0.1 s, `Stop` (fullyIdle false) 1.7-3.5 s later, and `PostToolUse` when the command
  ends. That's why silence past that point means *waiting for approval*, and why every `PreInvocation` must count as an event.
- **Cancel sends nothing.** A cancelled turn stays *working* until the next event or the 10-minute stale timeout. A cancel
  during an approval prompt leaves the inferred approval wait showing until the next event (decisions register C4).
- **Product** comes from `host.process_chain`, not `transcriptPath`: `language_server` < `Antigravity` (App), `agy` <
  `Antigravity IDE Helper (Plugin)` (IDE), `agy` < a shell (CLI). `transcriptPath` is under `~/.gemini/antigravity/` for
  both App and IDE.
- **Headless:** `session.interactive = false` when the `agy` process has `-p`/`--print`/`--prompt` in its flags.
- **Subagents** get their own `SessionStart` and `Stop`. The parent sends `Stop` fullyIdle false while a child runs.


## 5. Desk keypad (app ↔ board)

An optional setting, off by default, shows the sessions on a small USB touchscreen with nine keys (M12). Its firmware is in the
separate `tether-keypad` project, so the two sides can be updated at different times. The messages are the same over USB and
over Wi-Fi (M14), which has a setting of its own, also off by default.

One JSON object per line, in UTF-8. Both sides ignore message types and fields they don't know, and lines that aren't JSON
(the board's chip prints its own startup text). The board drops lines over 8,192 bytes.

**App → board:**

```json
{"v":1,"type":"hello"}
{"v":1,"type":"sessions","more":0,"sessions":[{"slot":0,"id":"claude-code:abc","name":"demo","agent":"Claude Code","state":"permission","guess":false,"age":120}]}
```

**Board → app:**

```json
{"v":1,"type":"hello","board":"fnk0104b","version":"0.1.0"}
{"v":1,"type":"open","id":"claude-code:abc"}
```

The `wifi` message, sent over USB only, is under "Wi-Fi setup" below.

`sessions` fields. The whole list goes every time, so a missed message fixes itself:

| Field | Meaning |
|---|---|
| `more` | How many rows didn't fit on the nine keys |
| `slot` | 0 to 8. A row keeps its key for as long as it lives. An empty key has no entry |
| `id` | The session key, `"<agent>:<native session id>"`. Returned by `open` |
| `name` | The project name, cut to at most 64 bytes of UTF-8 |
| `agent` | The name the notch shows, such as `Claude Code` or `Antigravity IDE` |
| `state` | `idle`, `working`, `permission`, `input`, `finished` or `failed` |
| `guess` | `true` for an inferred approval wait (§3) |
| `age` | Seconds in the current state, worked out when sending, so the board needs no clock |

The conversation over USB:
1. The app opens only a serial port whose USB ID is 303A:1001. Other Espressif boards may share that ID, so it sends **no
   session data until `hello` comes back**.
2. After opening, the app sends an empty line, which ends any half-sent line from before. Then it sends `hello` once a
   second. The board always answers a `hello` with its own.
3. After 10 s without an answer, the app closes the port. It leaves that device alone until it's replugged or the setting is
   turned off and on, unless it has answered before.
4. Once the board has answered, the app sends `sessions` when something in it other than `age` changes, and at least every
   5 s. After 15 s without one, the board shows "Disconnected".
5. The board also sends `hello` when it starts and on the first `sessions` after a disconnect. The app answers every `hello`
   with the list.
6. `open` means a key was tapped. The app does what a click on that session's row in the notch does: it marks the session as
   seen and brings it forward. It does nothing if the session has ended, and drops an `open` that arrives before `hello` on
   this connection, which may be left over from before a reconnect.

The app never changes the port's DTR and RTS lines: turning them off restarts the board.

### Wi-Fi setup (over USB)

App → board, only after `hello` and only when the user asks for it. The board ignores it over Wi-Fi:

```json
{"v":1,"type":"wifi","ssid":"Home","password":"...","key":"<64 hex digits>"}
```

Board → app, never repeating the password or key:

```json
{"v":1,"type":"wifi","ok":true}
```

- `ssid` is 1 to 32 bytes of UTF-8, and `password` at most 64. `password` is there even for an open network, as `""`.
- `key` is 32 random bytes that the app made. The app saves it *before* sending it, so a lost answer can't leave the two sides
  with different keys. The board holds one key.
- `ok` means the board saved the details, not that it joined the network.
- An empty `ssid`, with no other fields needed, makes the board forget everything.
- No answer within 5 s means the board's firmware has no Wi-Fi.

### The conversation over Wi-Fi

1. The app listens, and announces a Bonjour service of type `_tether-keypad._tcp` named `Tether`. It accepts connections from the
   local network only.
2. The board looks for the service once USB has been quiet for 15 s, and connects.
3. The connection uses TLS 1.2 with `TLS_PSK_WITH_AES_128_GCM_SHA256`, the shared key, and the identity `tether-keypad`. Neither
   side sends a message before that succeeds, so a device without the key gets nothing.
   The app turns TLS session reuse off: a reused session skips the key check.
4. From there it's the USB conversation from `hello` on: `sessions` on a change and at least every 5 s, and `open` for a tap.
   An `open` before `hello` is dropped here too.
5. The newest connection that passes the key check replaces the one before it, because a board that lost power doesn't say goodbye.
6. While the app talks over USB, the board closes Wi-Fi and ignores it. It sends each tap over the one it's using.

**Privacy:** only the fields above are sent. The Wi-Fi name, password and key go to the board during setup only, over USB, and the
board stores them unencrypted. The app never saves the password. Never prompts, commands, agent messages or a failed turn's error text.
