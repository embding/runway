// Darwin's socket and cancellation codes, which the Windows C runtime's
// errno and so Foundation's POSIXErrorCode leave out: the nearest it has.
#if os(Windows)
import Foundation

extension POSIXErrorCode {
    public static var ENOTCONN: POSIXErrorCode { .EPIPE }
    public static var ECANCELED: POSIXErrorCode { .EINTR }
    public static var EOPNOTSUPP: POSIXErrorCode { .ENOSYS }
    public static var ENOTSUP: POSIXErrorCode { .ENOSYS }
    public static var ETIMEDOUT: POSIXErrorCode { .EAGAIN }
    public static var ECONNREFUSED: POSIXErrorCode { .ENXIO }
    public static var ECONNRESET: POSIXErrorCode { .EPIPE }
    public static var ECONNABORTED: POSIXErrorCode { .EPIPE }
    public static var EADDRINUSE: POSIXErrorCode { .EBUSY }
    public static var EADDRNOTAVAIL: POSIXErrorCode { .ENXIO }
    public static var EHOSTUNREACH: POSIXErrorCode { .ENXIO }
    public static var ENETUNREACH: POSIXErrorCode { .ENXIO }
    public static var ENETDOWN: POSIXErrorCode { .ENXIO }
    public static var EWOULDBLOCK: POSIXErrorCode { .EAGAIN }
    public static var EINPROGRESS: POSIXErrorCode { .EBUSY }
    public static var EALREADY: POSIXErrorCode { .EBUSY }
}
#endif
