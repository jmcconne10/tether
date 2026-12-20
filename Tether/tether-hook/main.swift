// tether-hook: the small helper that agent hooks run (CLAUDE.md decision 1). Usage: `tether-hook <agent> [--record]`.
// It wraps the hook's stdin JSON in an envelope and sends it to Tether. All logic is in TetherCore's HookHelper,
// where it's unit tested. Always exits 0 with no output, so it can never block or break the agent (decision 2).

import Darwin
import Foundation
import TetherCore

// Read at most one byte past the cap, so an oversized payload is detected without buffering all of it.
let stdin = (try? FileHandle.standardInput.read(upToCount: HookHelper.maxPayloadBytes + 1)) ?? Data()

HookHelper.run(
    arguments: CommandLine.arguments,
    stdin: stdin,
    socketPath: SupportPaths.socketPath(),
    hookPID: getpid(),
    parentPID: getppid(),
    now: Date(),
    inspector: DarwinProcessInspector(),
    sender: UnixSocketSender(),
    environment: ProcessInfo.processInfo.environment)
exit(0)
