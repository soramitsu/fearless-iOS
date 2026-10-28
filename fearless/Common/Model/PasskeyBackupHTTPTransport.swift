import AuthenticationServices
import CloudKit
import CryptoKit
import Foundation

@available(iOS 15.0, macOS 12.0, *)
final class PasskeyBackupBoundedSessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private final class RequestCancellationState: @unchecked Sendable {
        let lock = NSLock()
        var isCancelled = false
    }

    private struct RequestState {
        var data = Data()
        var response: URLResponse?
        let continuation: CheckedContinuation<(Data, URLResponse), Error>
    }

    private let maximumResponseBytes: Int
    private let lock = NSLock()
    private var states: [Int: RequestState] = [:]

    init(maximumResponseBytes: Int) {
        self.maximumResponseBytes = maximumResponseBytes
    }

    var inFlightRequestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return states.count
    }

    static func redirectedRequest(_ request: URLRequest) -> URLRequest? {
        PasskeyBackupHTTPTransportPolicy.followsRedirects ? request : nil
    }

    func data(for request: URLRequest, session: URLSession) async throws -> (Data, URLResponse) {
        let task = session.dataTask(with: request)
        let cancellationState = RequestCancellationState()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                cancellationState.lock.lock()
                let wasCancelled = cancellationState.isCancelled
                if !wasCancelled {
                    lock.lock()
                    states[task.taskIdentifier] = RequestState(continuation: continuation)
                    lock.unlock()
                }
                cancellationState.lock.unlock()

                if wasCancelled {
                    task.cancel()
                    continuation.resume(throwing: CancellationError())
                } else {
                    task.resume()
                }
            }
        } onCancel: {
            self.cancel(task: task, cancellationState: cancellationState)
        }
    }

    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(Self.redirectedRequest(request))
    }

    func urlSession(
        _: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        if response.expectedContentLength > Int64(maximumResponseBytes) {
            resolveOversized(task: dataTask)
            completionHandler(.cancel)
            return
        }

        lock.lock()
        if var state = states[dataTask.taskIdentifier] {
            state.response = response
            states[dataTask.taskIdentifier] = state
        }
        lock.unlock()
        completionHandler(.allow)
    }

    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        var oversized = false
        lock.lock()
        if var state = states[dataTask.taskIdentifier] {
            let (nextCount, overflowed) = state.data.count.addingReportingOverflow(data.count)
            if overflowed || nextCount > maximumResponseBytes {
                oversized = true
            } else {
                state.data.append(data)
                states[dataTask.taskIdentifier] = state
            }
        }
        lock.unlock()

        if oversized {
            resolveOversized(task: dataTask)
            dataTask.cancel()
        }
    }

    func urlSession(
        _: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        lock.lock()
        let state = states.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        guard let state else {
            return
        }

        if let error {
            state.continuation.resume(throwing: error)
        } else if let response = state.response {
            state.continuation.resume(returning: (state.data, response))
        } else {
            state.continuation.resume(throwing: PasskeyBackupError.malformedChallengeServiceResponse)
        }
    }

    private func resolveOversized(task: URLSessionTask) {
        lock.lock()
        let state = states.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        state?.continuation.resume(throwing: PasskeyBackupError.challengeServiceResponseTooLarge)
    }

    private func cancel(
        task: URLSessionTask,
        cancellationState: RequestCancellationState
    ) {
        cancellationState.lock.lock()
        cancellationState.isCancelled = true
        lock.lock()
        let state = states.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        cancellationState.lock.unlock()

        task.cancel()
        state?.continuation.resume(throwing: CancellationError())
    }
}

@available(iOS 15.0, macOS 12.0, *)
final class URLSessionPasskeyBackupHTTPTransport: PasskeyBackupHTTPTransport {
    private let session: URLSession
    private let delegate: PasskeyBackupBoundedSessionDelegate

    init(
        configuration: URLSessionConfiguration? = nil,
        maximumResponseBytes: Int = PasskeyBackupHTTPTransportPolicy.maximumResponseBytes
    ) throws {
        guard (1 ... PasskeyBackupHTTPTransportPolicy.maximumResponseBytes)
            .contains(maximumResponseBytes) else {
            throw PasskeyBackupError.invalidResponseSizeLimit
        }
        guard let configuration = (configuration ?? .ephemeral).copy() as? URLSessionConfiguration else {
            throw PasskeyBackupError.invalidTransportConfiguration
        }
        configuration.timeoutIntervalForRequest = PasskeyBackupHTTPTransportPolicy.requestTimeout
        configuration.timeoutIntervalForResource = PasskeyBackupHTTPTransportPolicy.resourceTimeout
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        delegate = PasskeyBackupBoundedSessionDelegate(maximumResponseBytes: maximumResponseBytes)
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    var inFlightRequestCount: Int {
        delegate.inFlightRequestCount
    }

    func execute(_ request: PasskeyBackupHTTPRequest) async throws -> PasskeyBackupHTTPResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method
        for (key, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: key)
        }
        urlRequest.httpBody = request.body

        let (data, response) = try await delegate.data(for: urlRequest, session: session)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw PasskeyBackupError.malformedChallengeServiceResponse
        }

        return PasskeyBackupHTTPResponse(statusCode: httpResponse.statusCode, body: data)
    }
}
