import Darwin
import Foundation

/// Reads the real process table with `sysctl` (public, documented Darwin calls). Works for the user's own
/// processes, which is all the helper ever looks at.
public struct DarwinProcessInspector: ProcessInspector {
    public init() {}

    public func snapshot(pid: Int32) -> ProcessSnapshot? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        // sysctl succeeds with size 0 for a pid that doesn't exist.
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }

        let arguments = Self.arguments(pid: pid)
        // Prefer argv[0]: it keeps the name the process was started as ("claude", "-zsh"). The kernel's p_comm
        // is cut to 16 characters, and the executable path can be a version-named file behind a symlink
        // (Claude Code's native install runs ~/.local/share/claude/versions/<version>).
        let name: String
        if let argv0 = arguments?.first, !argv0.isEmpty {
            name = (argv0 as NSString).lastPathComponent
        } else {
            name = withUnsafeBytes(of: info.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }

        return ProcessSnapshot(pid: pid, parentPID: info.kp_eproc.e_ppid, name: name,
                               tty: Self.ttyPath(info.kp_eproc.e_tdev), arguments: arguments)
    }

    /// "/dev/ttys004" for a controlling terminal, nil for none (NODEV).
    private static func ttyPath(_ device: dev_t) -> String? {
        guard device != -1, let name = devname(device, S_IFCHR) else { return nil }
        return "/dev/" + String(cString: name)
    }

    /// The process's argv from KERN_PROCARGS2. Layout: argc (Int32), the executable path, NUL padding, then
    /// argc NUL-terminated strings (followed by the environment, which we never read).
    private static func arguments(pid: Int32) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, u_int(mib.count), &buffer, &size, nil, 0) == 0 else { return nil }

        let argc = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 }  // executable path
        while index < size, buffer[index] == 0 { index += 1 }  // padding
        var result: [String] = []
        while result.count < argc, index < size {
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            result.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return result.count == argc ? result : nil
    }
}
