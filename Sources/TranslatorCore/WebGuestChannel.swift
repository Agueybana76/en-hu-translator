import Foundation

/// A native guest uses the same invitation and room protocol as a web guest.
@MainActor
final class WebGuestChannel: RoomChannel {
    let id = UUID()
    var onPacket: ((RoomPacket) -> Void)?
    var onClose: (() -> Void)?
    var onReady: ((RoomDescriptor, RoomIdentity) -> Void)?
    private let invitation: RoomInvitation
    private let name: String
    private let session = URLSession(configuration: .ephemeral)
    private var socket: URLSessionWebSocketTask?
    private var receiver: Task<Void, Never>?
    private var sender: Task<Void, Never>?
    private var outgoing: AsyncStream<Data>.Continuation?
    private var closed = false

    init(invitation: RoomInvitation, name: String) { self.invitation = invitation; self.name = name }

    func start() {
        guard socket == nil, !closed else { return }
        let socket = session.webSocketTask(with: invitation.socketRequest)
        socket.maximumMessageSize = NearbyProtocol.maximumPacketBytes
        self.socket = socket
        let (stream, continuation) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingOldest(64))
        outgoing = continuation
        socket.resume()
        sender = Task { [weak self] in
            do {
                for await packet in stream { try await socket.send(.string(String(decoding: packet, as: UTF8.self))) }
            } catch { self?.close(notify: true) }
        }
        receiver = Task { [weak self] in
            do {
                var welcomed = false
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    guard let self, !self.closed else { return }
                    let data: Data
                    switch message {
                    case .data(let value): data = value
                    case .string(let value): data = Data(value.utf8)
                    @unknown default: throw NearbyError.invalidPacket
                    }
                    guard data.count <= NearbyProtocol.maximumPacketBytes else { throw NearbyError.invalidPacket }
                    let envelope = try JSONDecoder().decode(Envelope.self, from: data)
                    if !welcomed, envelope.type == "connected", let descriptor = envelope.room, let peerID = envelope.peerID {
                        guard RoomIdentity(name: descriptor.name).name == descriptor.name,
                              RoomIdentity(id: descriptor.host.id, name: descriptor.host.name) == descriptor.host else { throw NearbyError.invalidPacket }
                        welcomed = true
                        self.onReady?(descriptor, RoomIdentity(id: peerID, name: self.name))
                    } else if welcomed, envelope.type == "packet", let packet = envelope.packet {
                        self.onPacket?(try NearbyProtocol.decode(NearbyProtocol.encode(packet)))
                    } else { throw NearbyError.invalidPacket }
                }
            } catch { self?.close(notify: true) }
        }
    }

    func send(_ packet: RoomPacket) throws {
        _ = try NearbyProtocol.encode(packet)
        guard !closed, let outgoing else { throw NearbyError.disconnected }
        let data = try JSONEncoder().encode(Envelope(type: "packet", packet: packet))
        guard case .enqueued = outgoing.yield(data) else { throw WebSharingError.overloaded }
    }

    func close(notify: Bool) {
        guard !closed else { return }
        closed = true
        receiver?.cancel(); receiver = nil
        sender?.cancel(); sender = nil
        outgoing?.finish(); outgoing = nil
        socket?.cancel(with: .normalClosure, reason: nil); socket = nil
        session.invalidateAndCancel()
        if notify { onClose?() }
        onPacket = nil; onClose = nil; onReady = nil
    }

    private struct Envelope: Codable {
        var type: String
        var peerID: UUID?
        var room: RoomDescriptor?
        var packet: RoomPacket?
    }
}
