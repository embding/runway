// The equality and hash that Core Foundation gives Swift objects it meets
// (attribute values, mostly), on Windows: see runway_foundation.c.
#if os(Windows)
import Foundation

@_cdecl("runway_swift_equal")
public func _runwaySwiftEqual(_ a: UnsafeRawPointer?, _ b: UnsafeRawPointer?) -> UInt8 {
    if a == b { return 1 }
    guard let a, let b else { return 0 }
    let x = Unmanaged<AnyObject>.fromOpaque(a).takeUnretainedValue(), y = Unmanaged<AnyObject>.fromOpaque(b).takeUnretainedValue()
    guard let x = x as? NSObject else { return 0 }
    return x.isEqual(y) ? 1 : 0
}

@_cdecl("runway_swift_hash")
public func _runwaySwiftHash(_ a: UnsafeRawPointer?) -> UInt64 {
    guard let a else { return 0 }
    guard let x = Unmanaged<AnyObject>.fromOpaque(a).takeUnretainedValue() as? NSObject else { return UInt64(UInt(bitPattern: a)) }
    return UInt64(UInt(bitPattern: x.hash))
}
#endif
