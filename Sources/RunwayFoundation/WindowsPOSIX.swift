// POSIX names Mac code uses through Darwin that the Windows CRT lacks or
// spells differently: process and user ids, and the calls that return them.
// Windows has no POSIX users; the ids are those of a single local user.

#if os(Windows)
import Foundation
import WinSDK
@_exported import CRunwayFoundation   // stat, lstat, fstat

public typealias pid_t = Int32
public typealias uid_t = UInt32
public typealias gid_t = UInt32

public func getpid() -> pid_t { pid_t(GetCurrentProcessId()) }
public func getuid() -> uid_t { 501 }
public func geteuid() -> uid_t { 501 }
public func getgid() -> gid_t { 20 }
public func getegid() -> gid_t { 20 }

/// Darwin's, with its field names and nanosecond times (runway_stat.h).
public typealias stat = runway_file_status

public let SIGHUP: Int32 = 1
public let SIGQUIT: Int32 = 3
public let SIGKILL: Int32 = 9
public let SIGPIPE: Int32 = 13
public let SIGCHLD: Int32 = 20

/// Signal 0 asks whether the process exists; any other ends it, as Windows
/// has no signals between processes.
@discardableResult public func kill(_ pid: pid_t, _ signal: Int32) -> Int32 {
    guard pid > 0 else { _set_errno(ESRCH); return -1 }
    let access = signal == 0 ? DWORD(PROCESS_QUERY_LIMITED_INFORMATION) : DWORD(PROCESS_TERMINATE)
    guard let process = OpenProcess(access, false, DWORD(pid)) else {
        _set_errno(GetLastError() == DWORD(ERROR_ACCESS_DENIED) ? EPERM : ESRCH)
        return -1
    }
    defer { CloseHandle(process) }
    if signal == 0 {
        // An ended process can still be opened while anyone holds a handle to it.
        var code: DWORD = 0
        guard GetExitCodeProcess(process, &code), code == DWORD(STILL_ACTIVE) else { _set_errno(ESRCH); return -1 }
        return 0
    }
    guard TerminateProcess(process, UINT(128 + signal)) else { _set_errno(EPERM); return -1 }
    return 0
}

/// A terminal's size.
public struct winsize {
    public var ws_row: UInt16 = 0, ws_col: UInt16 = 0, ws_xpixel: UInt16 = 0, ws_ypixel: UInt16 = 0
    public init() {}
    public init(ws_row: UInt16, ws_col: UInt16, ws_xpixel: UInt16, ws_ypixel: UInt16) {
        self.ws_row = ws_row; self.ws_col = ws_col; self.ws_xpixel = ws_xpixel; self.ws_ypixel = ws_ypixel
    }
}

/// Windows' pseudoconsoles aren't descriptors a child could take as its
/// terminal, so there is none to open: fails with ENOSYS.
public func openpty(_ primary: UnsafeMutablePointer<Int32>, _ secondary: UnsafeMutablePointer<Int32>,
                    _ name: UnsafeMutablePointer<CChar>?, _ attributes: UnsafeMutableRawPointer?,
                    _ size: UnsafeMutablePointer<winsize>?) -> Int32 {
    _set_errno(ENOSYS)
    return -1
}

/// Sleeps at least `microseconds` (Windows sleeps in milliseconds).
@discardableResult public func usleep(_ microseconds: UInt32) -> Int32 {
    Sleep(DWORD((UInt64(microseconds) + 999) / 1000))
    return 0
}
#endif
