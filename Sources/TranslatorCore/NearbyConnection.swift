import Foundation
import Network
import Security

enum NearbyTLS {
    static func parameters(roomID: UUID, code: String) throws -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let key = try NearbyProtocol.key(roomID: roomID, code: code)
        let identity = Data("family-hu-v1".utf8)
        let keyData = key.withUnsafeBytes { DispatchData(bytes: $0) }
        let identityData = identity.withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(tls.securityProtocolOptions,
                                                keyData as __DispatchData, identityData as __DispatchData)
        // Apple's Network TLS-PSK support uses TLS 1.2. The room key authenticates
        // both ends; no certificate-verification bypass or unencrypted fallback.
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(tls.securityProtocolOptions,
                                                    tls_ciphersuite_t(rawValue: 0x00A8)!)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.includePeerToPeer = true
        return parameters
    }
}

/// Each connection has one outstanding receive, preserving packet order before
/// dispatching onto MainActor. Audio buffers never cross an unannotated callback.
@MainActor
final class NearbyConnection: RoomChannel {
    let id = UUID()
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "uk.co.familytranslator.nearby.connection")
    var onReady: (() -> Void)?
    var onPacket: ((RoomPacket) -> Void)?
    var onClose: (() -> Void)?
    private var closed = false
    private var timeout: Task<Void, Never>?

    init(_ connection: NWConnection) { self.connection = connection }

    func start() {
        connection.stateUpdateHandler = { @Sendable [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, !self.closed else { return }
                switch state {
                case .ready:
                    self.timeout?.cancel()
                    self.onReady?()
                    self.receiveHeader()
                case .failed, .cancelled: self.close()
                default: break
                }
            }
        }
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            self?.close()
        }
        connection.start(queue: queue)
    }

    func send(_ packet: RoomPacket) throws {
        guard !closed else { throw NearbyError.disconnected }
        let body = try NearbyProtocol.encode(packet)
        let count = UInt32(body.count)
        var framed = Data([UInt8(count >> 24), UInt8((count >> 16) & 255),
                           UInt8((count >> 8) & 255), UInt8(count & 255)])
        framed.append(body)
        connection.send(content: framed, completion: .contentProcessed { @Sendable [weak self] error in
            if error != nil { Task { @MainActor [weak self] in self?.close() } }
        })
    }

    func close(notify: Bool = true) {
        guard !closed else { return }
        closed = true
        timeout?.cancel()
        connection.stateUpdateHandler = nil
        connection.cancel()
        if notify { onClose?() }
        onReady = nil
        onPacket = nil
        onClose = nil
    }

    private func receiveHeader() {
        guard !closed else { return }
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { @Sendable [weak self] data, _, complete, error in
            Task { @MainActor [weak self] in
                guard let self, !self.closed else { return }
                guard error == nil, let data, data.count == 4 else { self.close(); return }
                let length = data.reduce(0) { ($0 << 8) | Int($1) }
                guard length > 0, length <= NearbyProtocol.maximumPacketBytes, !complete else {
                    self.close(); return
                }
                self.receiveBody(length)
            }
        }
    }

    private func receiveBody(_ length: Int) {
        connection.receive(minimumIncompleteLength: length, maximumLength: length) { @Sendable [weak self] data, _, complete, error in
            Task { @MainActor [weak self] in
                guard let self, !self.closed else { return }
                guard error == nil, let data, data.count == length else { self.close(); return }
                do { self.onPacket?(try NearbyProtocol.decode(data)) }
                catch { self.close(); return }
                if complete { self.close() } else { self.receiveHeader() }
            }
        }
    }
}
