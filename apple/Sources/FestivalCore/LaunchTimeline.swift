import Darwin
import Foundation
import os

/// Opt-in, Debug-only launch marks for `tools/cold_launch.py`.
///
/// With `FST_DEBUG_LAUNCH_TIMELINE=<path>` each ``mark(_:)`` appends `<ms since process start>\t<name>` to that file.
/// Release builds compile the body out, so call sites need no condition of their own.
public enum LaunchTimeline {
    #if DEBUG
    private static let handle = OSAllocatedUnfairLock<FileHandle?>(initialState: {
        guard let path = ProcessInfo.processInfo.environment["FST_DEBUG_LAUNCH_TIMELINE"], !path.isEmpty else { return nil }
        FileManager.default.createFile(atPath: path, contents: nil)
        return FileHandle(forWritingAtPath: path)
    }())

    private static let isRecording = handle.withLock { $0 != nil }

    private static let processStart: Double = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, UInt32(name.count), &info, &size, nil, 0) == 0 else { return Date().timeIntervalSince1970 }
        let start = info.kp_proc.p_starttime
        return Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
    }()
    #endif

    /// Records one named moment.
    ///
    /// - Parameter name: A static, content-free label (never a title, account or response).
    public static func mark(_ name: @autoclosure () -> String) {
        #if DEBUG
        guard isRecording else { return }
        let elapsed = (Date().timeIntervalSince1970 - processStart) * 1000
        let line = Data((String(format: "%.1f\t", elapsed) + name() + "\n").utf8)
        handle.withLock { try? $0?.write(contentsOf: line) }
        #endif
    }
}
