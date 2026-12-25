// Darwin for Linux and Windows: the platform's C library under Apple's
// module name, so `import Darwin` (POSIX calls, math, errno…) resolves.
#if canImport(Glibc)
@_exported import Glibc
#elseif canImport(Musl)
@_exported import Musl
#elseif os(Windows)
@_exported import ucrt
// Not Win32 (WinSDK): its names (UUID, sockaddr, INT…) would clash with
// Foundation's in Mac code. RunwayFoundation has the POSIX calls ucrt lacks.
@_exported import RunwayFoundation
#endif
@_exported import Foundation

#if canImport(Glibc) || canImport(Musl)
extension stat {
    // Darwin's names for the file times.
    public var st_atimespec: timespec { get { st_atim } set { st_atim = newValue } }
    public var st_mtimespec: timespec { get { st_mtim } set { st_mtim = newValue } }
    public var st_ctimespec: timespec { get { st_ctim } set { st_ctim = newValue } }
}
#endif
