import Foundation

@MainActor
public protocol LiveSocket: AnyObject {
    func send(_ text: String) async throws
    func receive() async throws -> Data
    func close()
}

public enum ConnectionFailure: LocalizedError, Sendable, Equatable {
    case authentication, rateLimited, unavailable, startupTimedOut, interrupted, finalizationUnconfirmed
    case rejected(String)

    public var canRetry: Bool {
        switch self {
        case .unavailable, .startupTimedOut, .interrupted: true
        default: false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .authentication: "OpenAI rejected the API key. Check your key and its access to GPT-Live in Settings."
        case .rateLimited: "OpenAI's usage limit was reached. Check your API billing and limits before starting again."
        case .unavailable: "The connection to OpenAI was lost. Check your internet connection."
        case .startupTimedOut: "OpenAI took too long to start listening. Please try again."
        case .interrupted: "The live session ended unexpectedly."
        case .finalizationUnconfirmed: "Listening has stopped, but OpenAI did not confirm the final session usage."
        case .rejected(let code): "OpenAI could not continue this session (\(code)). Please check your API access and try again."
        }
    }

    public static func api(code: String) -> ConnectionFailure {
        if ["invalid_api_key", "authentication_error", "permission_denied", "model_not_found"].contains(code) {
            return .authentication
        }
        if ["rate_limit_exceeded", "insufficient_quota", "rate_limit_error"].contains(code) { return .rateLimited }
        if ["server_error", "internal_error", "service_unavailable"].contains(code) { return .unavailable }
        // Show only a bounded, identifier-like code, never a server message that may include a key.
        let safe = String(code.filter { $0.isLetter || $0.isNumber || $0 == "_" }.prefix(64))
        return .rejected(safe.isEmpty ? "unknown" : safe)
    }
}

@MainActor
private final class FoundationLiveSocket: LiveSocket {
    private let session: URLSession
    private let task: URLSessionWebSocketTask

    init(apiKey: String) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 86_400
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
        var request = URLRequest(url: LiveProtocol.endpoint)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        task = session.webSocketTask(with: request)
        task.maximumMessageSize = 4 * 1_024 * 1_024
        task.resume()
    }

    func send(_ text: String) async throws {
        do { try await task.send(.string(text)) }
        catch { throw mappedError() }
    }

    func receive() async throws -> Data {
        do {
            switch try await task.receive() {
            case .string(let text): return Data(text.utf8)
            case .data(let data): return data
            @unknown default: throw ConnectionFailure.interrupted
            }
        } catch { throw mappedError() }
    }

    private func mappedError() -> ConnectionFailure {
        switch (task.response as? HTTPURLResponse)?.statusCode {
        case 401, 403, 404: .authentication
        case 429: .rateLimited
        default: .unavailable
        }
    }

    func close() {
        task.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }
}

/// One ordered event stream per connection. Audio is sent only after session.started.
@MainActor
public final class LiveConnection {
    public let events: AsyncThrowingStream<LiveEvent, Error>
    public private(set) var started = false
    public private(set) var finalized = false
    private var closing = false
    private var ended = false
    private var socket: (any LiveSocket)?
    private let continuation: AsyncThrowingStream<LiveEvent, Error>.Continuation
    private var receiver: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private let startupTimeout: Duration
    private let closeTimeout: Duration

    public init(socket: (any LiveSocket)? = nil, startupTimeout: Duration = .seconds(20),
                closeTimeout: Duration = .seconds(8)) {
        let stream = AsyncThrowingStream<LiveEvent, Error>.makeStream()
        events = stream.stream
        continuation = stream.continuation
        self.socket = socket
        self.startupTimeout = startupTimeout
        self.closeTimeout = closeTimeout
    }

    public func connect(apiKey: String) async throws {
        guard !ended else { throw ConnectionFailure.interrupted }
        if socket == nil { socket = FoundationLiveSocket(apiKey: apiKey) }
        receiver = Task { [weak self] in await self?.receiveEvents() }
        deadline = Task { [weak self, startupTimeout] in
            do { try await Task.sleep(for: startupTimeout) } catch { return }
            self?.fail(ConnectionFailure.startupTimedOut)
        }
        do { try await socket?.send(LiveProtocol.startMessage()) }
        catch { fail(error); throw error }
    }

    public func sendAudio(_ data: Data) async throws {
        guard started, !closing, !ended else { return }
        try await socket?.send(LiveProtocol.audioMessage(data))
    }

    public func declineDelegation(_ id: String) async throws {
        guard started, !closing, !ended else { return }
        let event: [String: String] = [
            "type": "session.instructions.append", "delegation_id": id,
            "content": "No external work is available. Translate what was said into the opposite language, Hungarian or English. Do not answer the speaker or describe a task."
        ]
        let text = String(decoding: try JSONEncoder().encode(event), as: UTF8.self)
        try await socket?.send(text)
    }

    public func requestClose() async {
        guard !closing, !ended else { return }
        closing = true
        deadline?.cancel()
        guard started else { tearDown(); return }
        deadline = Task { [weak self, closeTimeout] in
            do { try await Task.sleep(for: closeTimeout) } catch { return }
            self?.fail(ConnectionFailure.finalizationUnconfirmed)
        }
        do { try await socket?.send(LiveProtocol.closeMessage()) }
        catch { fail(ConnectionFailure.finalizationUnconfirmed) }
    }

    public func fail(_ error: Error) {
        guard !ended else { return }
        ended = true
        continuation.finish(throwing: error)
        deadline?.cancel()
        socket?.close()
    }

    public func tearDown() {
        ended = true
        deadline?.cancel()
        receiver?.cancel()
        socket?.close()
        continuation.finish()
    }

    private func receiveEvents() async {
        guard let socket else { return }
        do {
            while !Task.isCancelled, !ended {
                let event = try LiveEvent.decode(await socket.receive())
                guard !ended else { return }
                switch event {
                case .started:
                    if started { continue }
                    started = true
                    deadline?.cancel()
                case .closed:
                    finalized = true
                    ended = true
                    deadline?.cancel()
                case .error(let code, _):
                    fail(ConnectionFailure.api(code: code))
                    return
                default: break
                }
                if event != .ignored { continuation.yield(event) }
                if finalized { continuation.finish(); return }
            }
        } catch {
            if !ended, !Task.isCancelled {
                fail(closing ? ConnectionFailure.finalizationUnconfirmed : error)
            }
        }
    }
}
