import Foundation

/// Both the nearby TLS connection and a browser relay use the same room rules.
@MainActor
protocol RoomChannel: AnyObject {
    var id: UUID { get }
    var onPacket: ((RoomPacket) -> Void)? { get set }
    var onClose: (() -> Void)? { get set }
    func start()
    func send(_ packet: RoomPacket) throws
    func close(notify: Bool)
}
