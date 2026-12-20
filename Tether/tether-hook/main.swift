// tether-hook: the small helper that agent hooks run (CLAUDE.md decision 1). Usage: `tether-hook <agent> [--record] [--wait]`.
// It wraps the hook's stdin JSON in an envelope and sends it to Tether. All logic is in TetherCore's HookHelper,
// where it's unit tested. With `--wait` it prints the user's answer to a permission request, if there is one.
// Always exits 0, so it can never break the agent (decision 2).

import Darwin
import Foundation
import TetherCore

// Read at most one byte past the cap, so an oversized payload is detected without buffering all of it.
let stdin = (try? FileHandle.standardInput.read(upToCount: HookHelper.maxPayloadBytes + 1)) ?? Data()

let reply = HookHelper.run(
    arguments: CommandLine.arguments,
    stdin: stdin,
    socketPath: SupportPaths.socketPath(),
    hookPID: getpid(),
    parentPID: getppid(),
    now: Date(),
    inspector: DarwinProcessInspector(),
    sender: UnixSocketSender(),
    environment: ProcessInfo.processInfo.environment)
if let reply { FileHandle.standardOutput.write(reply) }
exit(0)
