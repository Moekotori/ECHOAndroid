import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Isolated, bounded metadata requests. Audio is streamed separately by
/// AVPlayer. URLSession's serial delegate queue owns this request's state.
final class IosBroadcastRequest: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private var bytes = Data()
    private let limit: Int
    private var redirects = 0
    private var continuation: CheckedContinuation<Data, Error>?

    private init(limit: Int, continuation: CheckedContinuation<Data, Error>) {
        self.limit = limit
        self.continuation = continuation
    }

    static func read(_ url: URL, limit: Int) async throws -> Data {
        guard IosBroadcastDirectory.web(url.absoluteString) != nil else { throw IosBroadcastError.invalid }
        return try await withCheckedThrowingContinuation { continuation in
            let delegate = IosBroadcastRequest(limit: limit, continuation: continuation)
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.urlCredentialStorage = nil
            config.urlCache = nil
            config.timeoutIntervalForRequest = 12
            config.timeoutIntervalForResource = 30
            config.httpAdditionalHeaders = ["User-Agent": "ECHO-Mobile/iOS"]
            let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
            session.dataTask(with: url).resume()
        }
    }

    private func finish(_ session: URLSession, _ result: Result<Data, Error>) {
        guard let reply = continuation else { return }
        continuation = nil
        session.invalidateAndCancel()
        reply.resume(with: result)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        redirects += 1
        guard redirects <= 5, let url = IosBroadcastDirectory.web(request.url?.absoluteString),
              response.url?.scheme != "https" || url.scheme == "https" else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            completionHandler(.cancel)
            finish(session, .failure(IosBroadcastError.server))
            return
        }
        if response.expectedContentLength > limit {
            completionHandler(.cancel)
            finish(session, .failure(IosBroadcastError.tooLarge))
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard data.count <= limit - bytes.count else {
            finish(session, .failure(IosBroadcastError.tooLarge))
            return
        }
        bytes.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            let failure: IosBroadcastError = (error as? URLError)?.code == .timedOut ? .timeout : .network
            finish(session, .failure(failure))
        } else {
            finish(session, .success(bytes))
        }
    }
}
