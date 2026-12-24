#if canImport(FoundationNetworking)
import FoundationNetworking

extension URLSessionConfiguration {
    /// The host has no iOS background transfer service. Requests and their delegate
    /// callbacks run within the app process using an ordinary session configuration.
    public class func background(withIdentifier identifier: String) -> URLSessionConfiguration {
        .default
    }

    /// A host session cannot arrange for the system to relaunch its app.
    public var sessionSendsLaunchEvents: Bool {
        get { false }
        set { }
    }
}

// MARK: Streaming responses

/// `URLSession.bytes(for:)`: the response as soon as its headers arrive, and
/// its body as it comes in (server-sent events, long downloads). corelibs only
/// has the calls that wait for the whole body.
extension URLSession {
    public struct AsyncBytes: AsyncSequence, @unchecked Sendable {
        public typealias Element = UInt8
        public let task: URLSessionDataTask
        let stream: AsyncThrowingStream<Data, Error>

        public struct AsyncIterator: AsyncIteratorProtocol {
            var chunk = Data()
            var index = 0
            var chunks: AsyncThrowingStream<Data, Error>.AsyncIterator
            public mutating func next() async throws -> UInt8? {
                while index >= chunk.count {
                    guard let more = try await chunks.next() else {
                        try Task.checkCancellation()
                        return nil
                    }
                    chunk = more
                    index = 0
                }
                defer { index += 1 }
                return chunk[chunk.startIndex + index]
            }
        }
        public func makeAsyncIterator() -> AsyncIterator { AsyncIterator(chunks: stream.makeAsyncIterator()) }
    }

    public func bytes(from url: URL, delegate: (any URLSessionTaskDelegate)? = nil) async throws -> (AsyncBytes, URLResponse) {
        try await bytes(for: URLRequest(url: url), delegate: delegate)
    }

    public func bytes(for request: URLRequest, delegate: (any URLSessionTaskDelegate)? = nil) async throws -> (AsyncBytes, URLResponse) {
        try Task.checkCancellation()
        let (stream, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
        // A session of its own (same configuration, so the same cookies, cache
        // and proxies): this one's delegate can't be asked for one task's data.
        let receiver = ByteStreamReceiver(continuation, delegate ?? (self.delegate as? any URLSessionTaskDelegate))
        let session = URLSession(configuration: configuration, delegate: receiver, delegateQueue: nil)
        let task = session.dataTask(with: request)
        continuation.onTermination = { reason in
            if case .cancelled = reason { task.cancel() }
        }
        let response = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (waiting: CheckedContinuation<URLResponse, Error>) in
                receiver.expect(waiting)
                task.resume()
                session.finishTasksAndInvalidate()
            }
        } onCancel: {
            task.cancel()
        }
        return (AsyncBytes(task: task, stream: stream), response)
    }
}

private final class ByteStreamReceiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let body: AsyncThrowingStream<Data, Error>.Continuation
    private let forward: (any URLSessionTaskDelegate)?
    private let lock = NSLock()
    private var response: CheckedContinuation<URLResponse, Error>?

    init(_ body: AsyncThrowingStream<Data, Error>.Continuation, _ forward: (any URLSessionTaskDelegate)?) {
        self.body = body
        self.forward = forward
    }

    func expect(_ waiting: CheckedContinuation<URLResponse, Error>) { lock.withLock { response = waiting } }
    private func taken() -> CheckedContinuation<URLResponse, Error>? {
        lock.withLock { defer { response = nil }; return response }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        taken()?.resume(returning: response)
        completionHandler(.allow)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if let r = dataTask.response { taken()?.resume(returning: r) }
        body.yield(data)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            taken()?.resume(throwing: error)
            body.finish(throwing: error)
        } else {
            if let r = task.response { taken()?.resume(returning: r) } else { taken()?.resume(throwing: URLError(.badServerResponse)) }
            body.finish()
        }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let forward else { return completionHandler(request) }
        forward.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: request, completionHandler: completionHandler)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard let forward else { return completionHandler(.performDefaultHandling, nil) }
        forward.urlSession(session, task: task, didReceive: challenge, completionHandler: completionHandler)
    }
}
#endif
