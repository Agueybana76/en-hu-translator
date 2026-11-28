import Foundation

/// Only our HTTPS invitation URLs may connect the app to a relay. The secret
/// stays in the fragment and is never sent as part of the page request.
public struct RoomInvitation: Equatable, Sendable, Identifiable {
    public static let host = "family-translator.cooperative-code.workers.dev"
    public let id: UUID
    public let url: URL
    let token: String

    public init?(qrPayload: String) {
        guard qrPayload.utf8.count <= 512, let url = URL(string: qrPayload) else { return nil }
        self.init(url: url)
    }

    public init?(url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host == Self.host,
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.query == nil, let fragment = parts.fragment,
              fragment.utf8.count == 43,
              fragment.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
        let path = parts.percentEncodedPath
        guard path.hasPrefix("/r/"), path.count == 39,
              let id = UUID(uuidString: String(path.dropFirst(3))) else { return nil }
        self.id = id
        self.url = url
        self.token = fragment
    }

    var socketRequest: URLRequest {
        let url = URL(string: "wss://\(Self.host)/api/rooms/\(id.uuidString.lowercased())/socket")!
        var request = URLRequest(url: url)
        request.setValue("family-translator-v1, invite.\(token)", forHTTPHeaderField: "Sec-WebSocket-Protocol")
        return request
    }
}
