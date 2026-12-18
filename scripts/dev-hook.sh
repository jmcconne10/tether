#!/bin/sh
# DEV ONLY. A stand-in for the tether-hook helper until M3 builds the real one, then delete this file.
# (The shipped product must not depend on shell scripts; see CLAUDE.md decision 1.)
#
# Reads an agent's hook JSON from stdin, wraps it in a v1 envelope (docs/protocol.md) with the hook's
# process chain, and sends it to Tether's socket. Always exits 0 with no output, so it can never block
# or break the agent (CLAUDE.md decision 2).
#
# Usage in a hook command:  /path/to/dev-hook.sh claude-code
# Env:
#   TETHER_SOCKET      socket path override (for testing)
#   TETHER_RECORD_DIR  if set, also save each raw payload there as a fixture candidate

agent="${1:-claude-code}"
sock="${TETHER_SOCKET:-$HOME/Library/Application Support/Tether/tether.sock}"
payload=$(cat)
[ -n "$payload" ] || exit 0

if [ -n "$TETHER_RECORD_DIR" ]; then
    mkdir -p "$TETHER_RECORD_DIR" 2>/dev/null &&
        printf '%s\n' "$payload" > "$TETHER_RECORD_DIR/$(date +%Y%m%dT%H%M%S)-$$.json" 2>/dev/null
fi

[ -S "$sock" ] || exit 0

# Ancestors of this script, nearest first. The app picks the agent's PID as the first one that
# isn't a shell, because agents usually run hooks through `sh -c`.
chain=""
pid=$PPID
i=0
while [ "$i" -lt 4 ] && [ -n "$pid" ] && [ "$pid" -gt 1 ]; do
    name=$(ps -o comm= -p "$pid" 2>/dev/null | sed 's#.*/##' | tr -cd 'A-Za-z0-9._-')
    chain="$chain${chain:+,}{\"pid\":$pid,\"name\":\"$name\"}"
    pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
    i=$((i + 1))
done

printf '{"v":1,"agent":"%s","received_at":"%s","host":{"hook_pid":%d,"process_chain":[%s]},"payload":%s}' \
    "$agent" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$$" "$chain" "$payload" |
    nc -U "$sock" 2>/dev/null
exit 0
