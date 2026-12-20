import Foundation

/// The logic of the `tether-hook` helper (CLAUDE.md decision 1): a dumb pipe that wraps an agent's stdin JSON
/// in a v1 envelope (docs/protocol.md §1) and sends it to Tether's socket. With `--wait`
/// it returns the app's answer for the agent to read on stdout. Every failure path returns nothing, so the helper always
/// exits 0 and at worst says nothing (decision 2).
public enum HookHelper {
    /// Bigger payloads are dropped. Hook JSON is small; the cap stops a runaway payload from being buffered.
    public static let maxPayloadBytes = 4 << 20

    /// How long `--wait` waits. Less than the hook's own 600 s timeout (ClaudeHookConfig) and more than the app's
    /// (SessionStore.requestTimeout), so the app normally gives up first.
    static let replyTimeout: TimeInterval = 590

    /// Ancestors beyond this are left out; the agent is normally within the first two or three.
    static let maxChainLength = 12

    /// Everything the helper does after reading stdin. `arguments` is the helper's argv
    /// (`tether-hook <agent> [--record] [--wait]`); `parentPID` is the process that ran the hook (usually `sh`).
    /// With `--record` the envelope goes to a file under `recordingsRoot` instead of the socket (PayloadRecorder).
    @discardableResult
    public static func run(arguments: [String], stdin: Data, socketPath: String, hookPID: Int32, parentPID: Int32,
                           now: Date, inspector: some ProcessInspector, sender: some EnvelopeSender,
                           recordingsRoot: String = SupportPaths.recordingsFolder(),
                           environment: [String: String] = [:]) -> Data? {
        guard arguments.count > 1 else { return nil }
        let record = arguments.dropFirst(2).contains("--record")
        // No socket means the app isn't running: stop before doing any work, so the agent isn't slowed down.
        // Recording doesn't need the app.
        guard record || FileManager.default.fileExists(atPath: socketPath) else { return nil }

        var chain: [ProcessChainEntry] = []
        var tty: String?
        var pid = parentPID
        // pid 1 is launchd, the root of every chain, so it's never interesting.
        while pid > 1, chain.count < maxChainLength, let process = inspector.snapshot(pid: pid) {
            let flags = flags(fromArguments: process.arguments ?? [])
            chain.append(ProcessChainEntry(pid: pid, name: process.name, flags: flags.isEmpty ? nil : flags))
            tty = tty ?? process.tty
            pid = process.parentPID
        }

        let host = HostInfo(hookPID: hookPID, processChain: chain, tty: tty,
                            env: allowedEnvironment(environment))
        // `--event <name>`: some agents' payloads don't name the event (Antigravity before 2.38), so the hook command
        // does. Passed through uninterpreted (docs/protocol.md §1).
        let options = Array(arguments.dropFirst(2))
        let event = options.firstIndex(of: "--event").flatMap { $0 + 1 < options.count ? options[$0 + 1] : nil }
        guard let data = envelope(agent: arguments[1], payload: stdin, host: host, receivedAt: now,
                                  hookEvent: event) else { return nil }
        if record {
            PayloadRecorder.write(envelope: data, payload: String(decoding: stdin, as: UTF8.self), agent: arguments[1],
                                  hookPID: hookPID, now: now, root: recordingsRoot, eventArgument: event)
        } else if options.contains("--wait") {
            // Only complete JSON reaches the agent: if the app quits halfway through, that's no answer.
            guard let reply = sender.request(data, toSocketAt: socketPath, timeout: replyTimeout),
                  case .object = try? OrderedJSON.parse(String(decoding: reply, as: UTF8.self)) else { return nil }
            return reply
        } else {
            sender.send(data, toSocketAt: socketPath)
        }
        return nil
    }

    /// Builds the envelope bytes, or nil if the payload shouldn't be sent (empty, too big, not a JSON object,
    /// or an invalid agent name). The payload bytes are embedded unmodified.
    public static func envelope(agent: String, payload: Data, host: HostInfo, receivedAt: Date,
                                hookEvent: String? = nil) -> Data? {
        guard payload.count <= maxPayloadBytes, isValidAgentName(agent),
              let text = String(data: payload, encoding: .utf8),
              case .object = try? OrderedJSON.parse(text)
        else { return nil }

        let safeEvent = hookEvent.map(PayloadRecorder.safeName).flatMap { $0.isEmpty ? nil : $0 }
        let header = Header(v: 1, agent: agent, receivedAt: receivedAt, host: host, hookEvent: safeEvent)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601  // whole seconds, which the app's .iso8601 decoder expects
        guard var data = try? encoder.encode(header), data.last == UInt8(ascii: "}") else { return nil }
        // Splice the payload in as raw bytes instead of re-encoding it, so the app sees exactly what the agent
        // sent (docs/protocol.md §1: "the agent's stdin JSON, unmodified").
        data.removeLast()
        data.append(Data(#","payload":"#.utf8))
        data.append(Data(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
        data.append(UInt8(ascii: "}"))
        return data
    }

    /// Option names from a process's argv (argv[0] excluded), for `ProcessChainEntry.flags`.
    /// Only tokens shaped like an option (`-p`, `--model`, `--append-system-prompt=…` cut at "=") are kept,
    /// so a prompt passed as an argument can't leak, even one that starts with "-".
    static func flags(fromArguments arguments: [String]) -> [String] {
        var result: [String] = []
        for argument in arguments.dropFirst() {
            if argument == "--" { break }  // the rest is positional
            let name = argument.split(separator: "=", maxSplits: 1).first.map(String.init) ?? ""
            guard name.utf8.count <= 64, name.wholeMatch(of: /--?[A-Za-z0-9][A-Za-z0-9-]*/) != nil else { continue }
            result.append(name)
            if result.count == 32 { break }
        }
        return result
    }

    /// The only environment variables that ever leave the helper. The rest can hold secrets.
    /// `CLAUDE_PROJECT_DIR` is the folder Claude Code was launched in, for jumping to the right editor window (M8).
    static func allowedEnvironment(_ environment: [String: String]) -> [String: String]? {
        let allowed = environment.filter { $0.key == "CLAUDE_PROJECT_DIR" && !$0.value.isEmpty }
        return allowed.isEmpty ? nil : allowed
    }

    /// Same rule as the envelope schema's `agent` pattern: `^[a-z0-9-]+$`.
    static func isValidAgentName(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.allSatisfy { (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) || $0 == 0x2D }
    }

    /// The envelope without its payload.
    private struct Header: Encodable {
        var v: Int
        var agent: String
        var receivedAt: Date
        var host: HostInfo
        var hookEvent: String?  // left out of the JSON when nil (synthesized encodeIfPresent)

        enum CodingKeys: String, CodingKey {
            case v, agent, host
            case receivedAt = "received_at"
            case hookEvent = "hook_event"
        }
    }
}
