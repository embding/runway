// The sockets under NWConnection and NWListener: BSD sockets watched by
// Dispatch on Linux, Winsock watched by a waiting thread on Windows.

import Foundation
import Dispatch
#if os(Linux)
import Glibc
#elseif os(Windows)
import WinSDK
import struct RunwayFoundation.timeval   // for Darwin's error codes; see Connection.swift
#endif

/// Reports that a socket is readable until it's cancelled.
protocol SocketWatch: AnyObject {
    func cancel()
}

enum Sock {
    enum Received: Equatable { case data, nothing, end, failed(NWError) }

    /// Socket address(es) for an endpoint (resolving names).
    static func addresses(_ e: NWEndpoint, type: Int32) -> Result<[(Int32, Data)], NWError> {
        start()
        switch e {
        case .unix(let path):
            // sockaddr_un: the family, then the path in 108 bytes.
            let bytes = Array(path.utf8)
            guard bytes.count < 108 else { return .failure(.posix(.ENAMETOOLONG)) }
            var raw = withUnsafeBytes(of: UInt16(AF_UNIX)) { Data($0) }
            raw.append(contentsOf: bytes)
            raw.append(Data(count: 108 - bytes.count))
            return .success([(Int32(AF_UNIX), raw)])
        case .hostPort(let host, let port):
            var hints = addrinfo()
            hints.ai_socktype = type
            #if os(Linux)
            hints.ai_flags = AI_ADDRCONFIG
            #endif
            var res: UnsafeMutablePointer<addrinfo>?
            let rc = getaddrinfo(host.debugDescription, String(port.rawValue), &hints, &res)
            guard rc == 0, let first = res else { return .failure(.dns(rc)) }
            defer { freeaddrinfo(first) }
            var out: [(Int32, Data)] = []
            var p: UnsafeMutablePointer<addrinfo>? = first
            while let a = p {
                out.append((a.pointee.ai_family, Data(bytes: a.pointee.ai_addr, count: Int(a.pointee.ai_addrlen))))
                p = a.pointee.ai_next
            }
            return .success(out)
        case .url(let u):
            guard let h = u.host else { return .failure(.posix(.EINVAL)) }
            let port = u.port.map { UInt16($0) } ?? (u.scheme == "https" ? 443 : 80)
            return addresses(.hostPort(host: .init(h), port: .init(rawValue: port)!), type: type)
        default:
            return .failure(.posix(.EINVAL))
        }
    }

    static func connect(_ e: NWEndpoint, type: Int32) -> Result<Int32, NWError> {
        switch addresses(e, type: type) {
        case .failure(let err): return .failure(err)
        case .success(let addrs):
            var last: NWError = .posix(.ECONNREFUSED)
            for (family, addr) in addrs {
                guard let fd = open(family, type) else { last = lastError; continue }
                let rc = withAddress(addr) { connectNow(fd, $0, $1) }
                if rc == 0 { return .success(fd) }
                last = lastError
                close(fd)
            }
            return .failure(last)
        }
    }

    /// A socket bound to the endpoint (and listening, for a stream), with its port.
    static func listen(_ e: NWEndpoint, type: Int32) -> Result<(Int32, UInt16?), NWError> {
        let addrs: [(Int32, Data)]
        switch addresses(e, type: type) {
        case .failure(let err): return .failure(err)
        case .success(let a): addrs = a
        }
        guard let (family, addr) = addrs.first else { return .failure(.posix(.EADDRNOTAVAIL)) }
        if case .unix(let path) = e { unlink(path) }
        guard let fd = open(family, type) else { return .failure(lastError) }
        guard withAddress(addr, { bindNow(fd, $0, $1) }) == 0,
              type != Int32(NWParameters.stream) || listenNow(fd) == 0 else {
            let err = lastError
            close(fd)
            return .failure(err)
        }
        guard family == Int32(AF_INET) || family == Int32(AF_INET6) else { return .success((fd, nil)) }
        // The port follows the family in both sockaddr_in and sockaddr_in6.
        var raw = [UInt8](repeating: 0, count: 128)
        raw.withUnsafeMutableBytes { nameNow(fd, $0.baseAddress!.assumingMemoryBound(to: sockaddr.self)) }
        return .success((fd, UInt16(raw[2]) << 8 | UInt16(raw[3])))
    }

    private static func withAddress<R>(_ a: Data, _ body: (UnsafePointer<sockaddr>, Int32) -> R) -> R {
        a.withUnsafeBytes { body($0.baseAddress!.assumingMemoryBound(to: sockaddr.self), Int32(a.count)) }
    }
}

#if os(Linux)
extension DispatchSource: SocketWatch {}

extension Sock {
    static func start() {}
    static var lastError: NWError { .posix(POSIXErrorCode(rawValue: errno) ?? .EIO) }

    fileprivate static func open(_ family: Int32, _ type: Int32) -> Int32? {
        let fd = socket(family, type | Int32(SOCK_CLOEXEC.rawValue), 0)
        return fd >= 0 ? fd : nil
    }
    fileprivate static func connectNow(_ fd: Int32, _ a: UnsafePointer<sockaddr>, _ n: Int32) -> Int32 { Glibc.connect(fd, a, socklen_t(n)) }
    fileprivate static func bindNow(_ fd: Int32, _ a: UnsafePointer<sockaddr>, _ n: Int32) -> Int32 {
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        return bind(fd, a, socklen_t(n))
    }
    fileprivate static func listenNow(_ fd: Int32) -> Int32 { Glibc.listen(fd, 128) }
    fileprivate static func nameNow(_ fd: Int32, _ a: UnsafeMutablePointer<sockaddr>) {
        var n = socklen_t(128)
        _ = getsockname(fd, a, &n)
    }

    static func accept(_ fd: Int32) -> Int32? {
        let c = Glibc.accept(fd, nil, nil)
        return c >= 0 ? c : nil
    }

    static func watch(_ fd: Int32, queue: DispatchQueue, _ readable: @escaping () -> Void) -> SocketWatch? {
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        src.setEventHandler(handler: readable)
        src.resume()
        return src as? DispatchSource
    }

    static func receive(_ fd: Int32, into buffer: inout Data, datagram: Bool) -> Received {
        var chunk = [UInt8](repeating: 0, count: 65536)
        let n = recv(fd, &chunk, chunk.count, Int32(MSG_DONTWAIT))
        if n > 0 { buffer.append(contentsOf: chunk[0..<n]); return .data }
        if n == 0 { return datagram ? .nothing : .end }
        return errno == EAGAIN || errno == EINTR ? .nothing : .failed(lastError)
    }

    static func send(_ fd: Int32, _ data: Data) -> NWError? {
        data.withUnsafeBytes { buf in
            var sent = 0
            while sent < buf.count {
                let n = Glibc.send(fd, buf.baseAddress! + sent, buf.count - sent, Int32(MSG_NOSIGNAL))
                if n < 0 { if errno == EINTR { continue }; return lastError }
                sent += n
            }
            return nil
        }
    }

    static func finishWriting(_ fd: Int32) { _ = shutdown(fd, Int32(SHUT_WR)) }
    static func close(_ fd: Int32) { _ = Glibc.close(fd) }
    static func unlink(_ path: String) { _ = Glibc.unlink(path) }
}
#elseif os(Windows)
// A SOCKET is a kernel handle, of which 32 bits are ever used: it's kept in
// an Int32, as Linux's descriptors are.
private func handle(_ fd: Int32) -> SOCKET { SOCKET(UInt32(bitPattern: fd)) }

/// A thread that waits for a socket's events (WSAEventSelect), asleep
/// meanwhile. Each wait goes on once the last event was handled.
private final class WinsockWatch: SocketWatch, @unchecked Sendable {
    private let network: HANDLE
    private let stop: HANDLE

    init?(_ s: SOCKET, queue: DispatchQueue, _ readable: @escaping () -> Void) {
        guard let network = CreateEventW(nil, false, false, nil), let stop = CreateEventW(nil, true, false, nil) else { return nil }
        self.network = network
        self.stop = stop
        guard WSAEventSelect(s, network, FD_READ | FD_ACCEPT | FD_CLOSE) == 0 else {
            CloseHandle(network); CloseHandle(stop)
            return nil
        }
        nonisolated(unsafe) let readable = readable
        // The thread keeps this object, and so the events, alive while it runs.
        let thread = Thread { [self] in
            // Whatever came before the watch began.
            queue.sync { readable() }
            var events: [HANDLE?] = [self.stop, self.network]
            while WaitForMultipleObjects(2, &events, false, INFINITE) == WAIT_OBJECT_0 + 1 {
                queue.sync { readable() }
            }
        }
        thread.name = "runway.socket"
        thread.start()
    }

    func cancel() { SetEvent(stop) }

    deinit { CloseHandle(network); CloseHandle(stop) }
}

extension Sock {
    private static let started: Bool = {
        var data = WSADATA()
        return WSAStartup(0x0202, &data) == 0
    }()
    static func start() { _ = started }

    static var lastError: NWError {
        switch WSAGetLastError() {
        case WSAECONNREFUSED: return .posix(.ECONNREFUSED)
        case WSAECONNRESET: return .posix(.ECONNRESET)
        case WSAECONNABORTED: return .posix(.ECONNABORTED)
        case WSAETIMEDOUT: return .posix(.ETIMEDOUT)
        case WSAEADDRINUSE: return .posix(.EADDRINUSE)
        case WSAEADDRNOTAVAIL: return .posix(.EADDRNOTAVAIL)
        case WSAENETUNREACH: return .posix(.ENETUNREACH)
        case WSAEHOSTUNREACH: return .posix(.EHOSTUNREACH)
        case WSAENOTCONN: return .posix(.ENOTCONN)
        case WSAEACCES: return .posix(.EACCES)
        case WSAEINVAL: return .posix(.EINVAL)
        default: return .posix(.EIO)
        }
    }

    fileprivate static func open(_ family: Int32, _ type: Int32) -> Int32? {
        let s = WSASocketW(family, type, 0, nil, 0, DWORD(WSA_FLAG_OVERLAPPED) | DWORD(WSA_FLAG_NO_HANDLE_INHERIT))
        return s == INVALID_SOCKET ? nil : Int32(truncatingIfNeeded: s)
    }
    fileprivate static func connectNow(_ fd: Int32, _ a: UnsafePointer<sockaddr>, _ n: Int32) -> Int32 { WinSDK.connect(handle(fd), a, n) }
    fileprivate static func bindNow(_ fd: Int32, _ a: UnsafePointer<sockaddr>, _ n: Int32) -> Int32 { WinSDK.bind(handle(fd), a, n) }
    fileprivate static func listenNow(_ fd: Int32) -> Int32 { WinSDK.listen(handle(fd), 128) }
    fileprivate static func nameNow(_ fd: Int32, _ a: UnsafeMutablePointer<sockaddr>) {
        var n: Int32 = 128
        _ = getsockname(handle(fd), a, &n)
    }

    static func accept(_ fd: Int32) -> Int32? {
        let c = WinSDK.accept(handle(fd), nil, nil)
        guard c != INVALID_SOCKET else { return nil }
        // It starts with the listener's events; its own watch sets others.
        _ = WSAEventSelect(c, nil, 0)
        return Int32(truncatingIfNeeded: c)
    }

    static func watch(_ fd: Int32, queue: DispatchQueue, _ readable: @escaping () -> Void) -> SocketWatch? {
        WinsockWatch(handle(fd), queue: queue, readable)
    }

    /// Reads all there is: the event that a peer closed comes only once.
    static func receive(_ fd: Int32, into buffer: inout Data, datagram: Bool) -> Received {
        var chunk = [CChar](repeating: 0, count: 65536)
        var result = Received.nothing
        while true {
            let n = recv(handle(fd), &chunk, Int32(chunk.count), 0)
            if n > 0 {
                chunk.withUnsafeBytes { buffer.append(contentsOf: $0[0..<Int(n)]) }
                if datagram { return .data }
                result = .data
                continue
            }
            if n == 0 { return datagram ? .nothing : .end }
            return WSAGetLastError() == WSAEWOULDBLOCK ? result : .failed(lastError)
        }
    }

    static func send(_ fd: Int32, _ data: Data) -> NWError? {
        data.withUnsafeBytes { buf in
            var sent = 0
            while sent < buf.count {
                let n = WinSDK.send(handle(fd), buf.baseAddress!.assumingMemoryBound(to: CChar.self) + sent, Int32(clamping: buf.count - sent), 0)
                if n >= 0 { sent += Int(n); continue }
                guard WSAGetLastError() == WSAEWOULDBLOCK else { return lastError }
                // The watch made the socket non-blocking: wait for room.
                var p = WSAPOLLFD(fd: handle(fd), events: Int16(POLLWRNORM), revents: 0)
                if WSAPoll(&p, 1, -1) < 0 { return lastError }
            }
            return nil
        }
    }

    static func finishWriting(_ fd: Int32) { _ = shutdown(handle(fd), SD_SEND) }
    static func close(_ fd: Int32) { _ = closesocket(handle(fd)) }
    static func unlink(_ path: String) { _ = path.withCString(encodedAs: UTF16.self) { DeleteFileW($0) } }
}
#endif
