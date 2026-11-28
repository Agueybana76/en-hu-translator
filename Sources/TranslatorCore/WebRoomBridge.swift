import Foundation
import Observation

public enum WebSharingState: Sendable { case off, connecting, ready, failed }

public enum WebSharingError: LocalizedError {
    case unavailable, disconnected, invalidMessage, overloaded

    public var errorDescription: String? {
        switch self {
        case .unavailable: "Web sharing could not start. Check the host's internet connection and try again."
        case .disconnected: "Web sharing disconnected. Create a new invitation to let browser guests rejoin."
        case .invalidMessage: "The web connection sent an incompatible message."
        case .overloaded: "The web connection could not keep up. Create a new invitation to reconnect."
        }
    }
}

/// The relay never receives the OpenAI key. The native host remains responsible
/// for admitting participants, transcribing audio, and retaining the transcript.
@MainActor @Observable
public final class WebRoomBridge {
    public static let productionURL = URL(string: "https://family-translator.cooperative-code.workers.dev")!
    public private(set) var state: WebSharingState = .off
    public private(set) var invitationURL: URL?
    public private(set) var errorMessage: String?

    @ObservationIgnored private let baseURL: URL
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private var socket: URLSessionWebSocketTask?
    @ObservationIgnored private var receiver: Task<Void, Never>?
    @ObservationIgnored private var sender: Task<Void, Never>?
    @ObservationIgnored private var outgoing: AsyncStream<Data>.Continuation?
    @ObservationIgnored private var channels: [UUID: WebRoomChannel] = [:]
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private weak var room: NearbyRoom?

    public init(baseURL: URL = WebRoomBridge.productionURL) {
        self.baseURL = baseURL
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        session = URLSession(configuration: configuration)
    }

    public func start(room: NearbyRoom) async {
        stop()
        guard room.role == .hosting, let descriptor = room.room else { return }
        let current = generation
        self.room = room
        state = .connecting
        do {
            var request = URLRequest(url: baseURL.appendingPathComponent("api/rooms"))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(CreateRequest(room: descriptor))
            let (data, response) = try await session.data(for: request)
            guard !Task.isCancelled, generation == current, room.role == .hosting else { return }
            guard let response = response as? HTTPURLResponse, response.statusCode == 201 else {
                throw WebSharingError.unavailable
            }
            let invitation = try JSONDecoder().decode(CreatedRoom.self, from: data)
            guard UUID(uuidString: invitation.id) != nil,
                  invitation.token.count == 43, invitation.hostToken.count == 43 else {
                throw WebSharingError.invalidMessage
            }
            let roomURL = baseURL.appendingPathComponent("r").appendingPathComponent(invitation.id)
            var shareURL = URLComponents(url: roomURL, resolvingAgainstBaseURL: false)!
            shareURL.fragment = invitation.token
            var socketURL = URLComponents(url: baseURL.appendingPathComponent("api/rooms/\(invitation.id)/socket"), resolvingAgainstBaseURL: false)!
            socketURL.scheme = baseURL.scheme == "https" ? "wss" : "ws"
            var socketRequest = URLRequest(url: socketURL.url!)
            socketRequest.setValue("Bearer \(invitation.hostToken)", forHTTPHeaderField: "Authorization")
            let socket = session.webSocketTask(with: socketRequest)
            self.socket = socket
            socket.resume()
            let first = try await read(socket)
            guard !Task.isCancelled, generation == current else { socket.cancel(); return }
            guard first.type == "ready" else { throw WebSharingError.invalidMessage }
            let (stream, continuation) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingOldest(256))
            outgoing = continuation
            sender = Task { [weak self] in
                do {
                    for await packet in stream {
                        try await socket.send(.string(String(decoding: packet, as: UTF8.self)))
                    }
                } catch { self?.failed(current: current) }
            }
            invitationURL = shareURL.url
            state = .ready
            receiver = Task { [weak self] in
                do {
                    while !Task.isCancelled {
                        let envelope = try await self?.read(socket)
                        guard let self, let envelope, self.generation == current else { return }
                        try self.receive(envelope)
                    }
                } catch { self?.failed(current: current) }
            }
        } catch {
            guard generation == current, !Task.isCancelled else { return }
            stop()
            state = .failed
            errorMessage = WebSharingError.unavailable.localizedDescription
        }
    }

    public func stop() {
        generation = UUID()
        receiver?.cancel(); receiver = nil
        sender?.cancel(); sender = nil
        outgoing?.finish(); outgoing = nil
        socket?.cancel(with: .normalClosure, reason: nil); socket = nil
        let oldChannels = Array(channels.values)
        channels.removeAll()
        for channel in oldChannels { channel.close(notify: true) }
        room = nil
        invitationURL = nil
        errorMessage = nil
        state = .off
    }

    private func failed(current: UUID) {
        guard generation == current else { return }
        stop()
        state = .failed
        errorMessage = WebSharingError.disconnected.localizedDescription
    }

    private func read(_ socket: URLSessionWebSocketTask) async throws -> RelayEnvelope {
        let message = try await socket.receive()
        let data: Data
        switch message {
        case .data(let value): data = value
        case .string(let value): data = Data(value.utf8)
        @unknown default: throw WebSharingError.invalidMessage
        }
        guard data.count <= 2_097_152 else { throw WebSharingError.invalidMessage }
        return try JSONDecoder().decode(RelayEnvelope.self, from: data)
    }

    private func receive(_ envelope: RelayEnvelope) throws {
        guard let room, room.role == .hosting else { stop(); return }
        switch envelope.type {
        case "peerOpened":
            guard let id = envelope.peerID, channels[id] == nil else { throw WebSharingError.invalidMessage }
            let channel = WebRoomChannel(id: id)
            channel.sendPacket = { [weak self] packet in
                try self?.enqueue(.init(type: "packet", peerID: id, packet: packet))
            }
            channel.didClose = { [weak self] in
                guard let self, self.channels.removeValue(forKey: id) != nil else { return }
                try? self.enqueue(.init(type: "disconnect", peerID: id))
            }
            channels[id] = channel
            room.acceptChannel(channel)
        case "packet":
            guard let id = envelope.peerID, let packet = envelope.packet else { throw WebSharingError.invalidMessage }
            // Apply exactly the same packet limits as the nearby transport.
            let checked = try NearbyProtocol.decode(NearbyProtocol.encode(packet))
            channels[id]?.onPacket?(checked)
        case "peerClosed":
            guard let id = envelope.peerID else { throw WebSharingError.invalidMessage }
            channels.removeValue(forKey: id)?.close(notify: true)
        case "ended": throw WebSharingError.disconnected
        default: throw WebSharingError.invalidMessage
        }
    }

    private func enqueue(_ envelope: RelayEnvelope) throws {
        let data = try JSONEncoder().encode(envelope)
        guard let outgoing else { throw WebSharingError.disconnected }
        switch outgoing.yield(data) {
        case .enqueued: break
        case .dropped: throw WebSharingError.overloaded
        case .terminated: throw WebSharingError.disconnected
        @unknown default: throw WebSharingError.disconnected
        }
    }

    private struct CreateRequest: Encodable { let room: RoomDescriptor }
    private struct CreatedRoom: Decodable { let id: String; let token: String; let hostToken: String }
    private struct RelayEnvelope: Codable {
        var type: String
        var peerID: UUID?
        var packet: RoomPacket?
    }
}

@MainActor
private final class WebRoomChannel: RoomChannel {
    let id: UUID
    var onPacket: ((RoomPacket) -> Void)?
    var onClose: (() -> Void)?
    var sendPacket: ((RoomPacket) throws -> Void)?
    var didClose: (() -> Void)?
    private var closed = false

    init(id: UUID) { self.id = id }
    func start() { }
    func send(_ packet: RoomPacket) throws {
        guard !closed, let sendPacket else { throw WebSharingError.disconnected }
        try sendPacket(packet)
    }
    func close(notify: Bool) {
        guard !closed else { return }
        closed = true
        didClose?()
        if notify { onClose?() }
        onClose = nil; onPacket = nil; sendPacket = nil; didClose = nil
    }
}
