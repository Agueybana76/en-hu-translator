import Foundation
import CoreImage.CIFilterBuiltins
import Testing
import Vision
@testable import TranslatorCore

@Suite struct RoomInvitationTests {
    @Test func acceptsOnlyCompleteInvitationsOnOurHTTPSDomain() throws {
        let url = "https://\(RoomInvitation.host)/r/12345678-1234-1234-1234-123456789012#\(String(repeating: "A", count: 43))"
        let invitation = try #require(RoomInvitation(url: URL(string: url)!))
        #expect(invitation.id.uuidString.lowercased() == "12345678-1234-1234-1234-123456789012")
        #expect(invitation.socketRequest.url?.scheme == "wss")
        #expect(invitation.socketRequest.url?.fragment == nil)
        #expect(invitation.socketRequest.url?.query == nil)
        for invalid in [
            url.replacingOccurrences(of: "https:", with: "http:"),
            url.replacingOccurrences(of: RoomInvitation.host, with: "evil.example"),
            url.replacingOccurrences(of: RoomInvitation.host, with: RoomInvitation.host + ".evil.example"),
            url.replacingOccurrences(of: RoomInvitation.host, with: "user@" + RoomInvitation.host),
            url.replacingOccurrences(of: RoomInvitation.host, with: RoomInvitation.host + ":443"),
            url.replacingOccurrences(of: "/r/", with: "/api/"),
            url.replacingOccurrences(of: "#", with: "?token="),
            url.replacingOccurrences(of: "#", with: "/#"),
            String(url.dropLast()),
        ] { #expect(RoomInvitation(url: URL(string: invalid)!) == nil) }
    }

    @Test func decodesGeneratedRoomQRAndRejectsUnrelatedPayloads() throws {
        let payload = "https://\(RoomInvitation.host)/r/12345678-1234-1234-1234-123456789012#\(String(repeating: "B", count: 43))"
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        let code = try #require(filter.outputImage)
        let extent = code.extent.insetBy(dx: -4, dy: -4)
        let padded = code.composited(over: CIImage(color: .white).cropped(to: extent)).transformed(by: .init(scaleX: 8, y: 8))
        let image = try #require(CIContext().createCGImage(padded, from: padded.extent))
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(cgImage: image).perform([request])
        let decoded = try #require(request.results?.first?.payloadStringValue)
        #expect(RoomInvitation(qrPayload: decoded)?.url.absoluteString == payload)
        #expect(RoomInvitation(qrPayload: "hello") == nil)
        #expect(RoomInvitation(qrPayload: "https://example.com") == nil)
        #expect(RoomInvitation(qrPayload: String(repeating: "x", count: 513)) == nil)
    }
}
