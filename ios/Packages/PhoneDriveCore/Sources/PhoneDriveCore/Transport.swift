import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum TransportEvent: Sendable {
    case opened(subprotocol: String?)
    case text(String)
    case binary([UInt8])
    case closed(String?)
}

/// The WebSocket the NT4 client runs over. Abstracted so the protocol logic
/// can be tested without a network.
public protocol NT4Transport: AnyObject {
    /// Delivered on an arbitrary thread.
    var onEvent: (@Sendable (TransportEvent) -> Void)? { get set }
    var supportsPing: Bool { get }
    func connect(url: URL, subprotocols: [String])
    func sendText(_ text: String)
    func sendBinary(_ bytes: [UInt8])
    /// Calls `pong` with nil on a PONG, or an error description.
    func sendPing(_ pong: @escaping @Sendable (String?) -> Void)
    func close()
}

/// `URLSessionWebSocketTask` transport. One instance per connection attempt.
public final class URLSessionTransport: NSObject, NT4Transport, URLSessionWebSocketDelegate, @unchecked Sendable {
    public var onEvent: (@Sendable (TransportEvent) -> Void)?
    public var supportsPing: Bool { true }

    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private let lock = NSLock()
    private var closed = false

    public override init() { super.init() }

    public func connect(url: URL, subprotocols: [String]) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3
        #if !canImport(FoundationNetworking)
        config.waitsForConnectivity = false
        #endif
        let delegateQueue = OperationQueue()
        delegateQueue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: config, delegate: self, delegateQueue: delegateQueue)
        #if canImport(FoundationNetworking)
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        if !subprotocols.isEmpty {
            request.setValue(subprotocols.joined(separator: ", "), forHTTPHeaderField: "Sec-WebSocket-Protocol")
        }
        let task = session.webSocketTask(with: request)
        #else
        let task = session.webSocketTask(with: url, protocols: subprotocols)
        #endif
        task.maximumMessageSize = 1 << 20
        lock.lock(); self.session = session; self.task = task; lock.unlock()
        task.resume()
    }

    public func sendText(_ text: String) {
        currentTask()?.send(.string(text)) { [weak self] error in
            if let error { self?.finish(error.localizedDescription) }
        }
    }

    public func sendBinary(_ bytes: [UInt8]) {
        currentTask()?.send(.data(Data(bytes))) { [weak self] error in
            if let error { self?.finish(error.localizedDescription) }
        }
    }

    public func sendPing(_ pong: @escaping @Sendable (String?) -> Void) {
        guard let task = currentTask() else { pong("not connected"); return }
        task.sendPing { error in pong(error?.localizedDescription) }
    }

    public func close() {
        lock.lock()
        closed = true
        let task = self.task, session = self.session
        self.task = nil; self.session = nil
        lock.unlock()
        task?.cancel(with: .normalClosure, reason: nil)
        session?.invalidateAndCancel()
    }

    private func currentTask() -> URLSessionWebSocketTask? {
        lock.lock(); defer { lock.unlock() }
        return closed ? nil : task
    }

    private func receiveLoop() {
        guard let task = currentTask() else { return }
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case let .success(message):
                switch message {
                case let .string(s): self.onEvent?(.text(s))
                case let .data(d): self.onEvent?(.binary([UInt8](d)))
                @unknown default: break
                }
                self.receiveLoop()
            case let .failure(error):
                self.finish(error.localizedDescription)
            }
        }
    }

    private func finish(_ reason: String?) {
        lock.lock()
        let already = closed
        closed = true
        lock.unlock()
        guard !already else { return }
        onEvent?(.closed(reason))
        close()
    }

    // MARK: URLSessionWebSocketDelegate

    public func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                           didOpenWithProtocol protocol: String?) {
        onEvent?(.opened(subprotocol: `protocol`))
        receiveLoop()
    }

    public func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                           didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        finish("closed (\(closeCode.rawValue))")
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(error?.localizedDescription ?? "connection ended")
    }
}
