import Foundation
import Network
import Testing
@testable import TranslatorCore

@Suite struct NearbyRoomTests {
    @Test func preservesIndependentMicrophonesWithMatchingEventIDs() {
        var timeline = CaptionTimeline()
        let a = TranscriptOrigin(participantID: UUID(), name: "Simon", streamID: UUID())
        let b = TranscriptOrigin(participantID: UUID(), name: "Anna", streamID: UUID())
        timeline.append(.init(id: "1", source: .translation, text: "Hello", startMilliseconds: 0, endMilliseconds: 100, origin: a))
        timeline.append(.init(id: "1", source: .translation, text: "Szia", startMilliseconds: 0, endMilliseconds: 100, origin: b))
        timeline.append(.init(id: "2", source: .translation, text: " there.", startMilliseconds: 150, endMilliseconds: 300, origin: a))
        #expect(timeline.captions.count == 2)
        #expect(timeline.captions.first(where: { $0.origin == a })?.text == "Hello there.")
        #expect(timeline.captions.first(where: { $0.origin == b })?.text == "Szia")
    }

    @Test func roomCodesAndAudioPacketsAreValidated() throws {
        let code = NearbyProtocol.makeCode()
        #expect(code.count == 12)
        #expect(try NearbyProtocol.normalizeCode(NearbyProtocol.displayCode(code).lowercased()) == code)
        #expect(throws: NearbyError.self) { try NearbyProtocol.normalizeCode("1234") }
        let roomID = UUID()
        #expect(try NearbyProtocol.key(roomID: roomID, code: code) != NearbyProtocol.key(roomID: UUID(), code: code))
        let packet = RoomPacket.audio(id: UUID(), streamID: UUID(), samples: Data([0, 1, 2]))
        #expect(throws: (any Error).self) { try NearbyProtocol.decode(NearbyProtocol.encode(packet)) }
        #expect(throws: (any Error).self) { try NearbyProtocol.decode(Data(repeating: 0, count: 2_097_153)) }
    }

    @Test @MainActor func encryptedRoomSharesConcurrentAudioSnapshotClearAndDisconnect() async throws {
        let host = NearbyRoom(identity: .init(name: "Host"))
        let a = NearbyRoom(identity: .init(name: "Simon"))
        let b = NearbyRoom(identity: .init(name: "Anna"))
        let late = NearbyRoom(identity: .init(name: "Reader"))
        defer { a.leave(); b.leave(); late.leave(); host.leave() }
        try host.host(name: "Host", advertise: false)
        try await eventually { host.listeningPort != nil }
        let room = try #require(host.room)
        let code = try #require(host.code)
        let endpoint = NWEndpoint.hostPort(host: "::1", port: .init(rawValue: try #require(host.listeningPort))!)
        try a.join(descriptor: room, endpoint: endpoint, code: code)
        try b.join(descriptor: room, endpoint: endpoint, code: code)
        do { try await eventually { a.role == .joined && b.role == .joined && host.participants.count == 3 } }
        catch {
            Issue.record("Join states: host=\(host.role), a=\(a.role), b=\(b.role); notices: \(a.notice ?? "none"), \(b.notice ?? "none")")
            throw error
        }

        var streams: [UUID: UUID] = [:]
        var received: [UUID: Data] = [:]
        host.onMicrophoneRequest = { identity, enabled in
            let stream = enabled ? UUID() : nil
            streams[identity.id] = stream
            host.setMicrophone(identity.id, state: enabled ? .live : .off, streamID: stream)
        }
        host.onAudio = { identity, stream, data in
            received[identity] = data
            let name = identity == a.identity.id ? "Simon" : "Anna"
            host.publish(.init(id: "same-event-id", source: .translation, text: name,
                               startMilliseconds: 0, endMilliseconds: 100,
                               origin: .init(participantID: identity, name: name, streamID: stream)))
        }
        a.requestMicrophone(true)
        b.requestMicrophone(true)
        try await eventually {
            a.participants.first(where: { $0.id == a.identity.id })?.microphone == .live &&
            b.participants.first(where: { $0.id == b.identity.id })?.microphone == .live
        }
        let streamA = try #require(streams[a.identity.id])
        let streamB = try #require(streams[b.identity.id])
        async let sendA: Void = a.sendAudio(Data([1, 0]), streamID: streamA)
        async let sendB: Void = b.sendAudio(Data([2, 0]), streamID: streamB)
        try await sendA
        try await sendB
        try await eventually { a.timeline.captions.count == 2 && b.timeline.captions.count == 2 }
        #expect(received[a.identity.id] == Data([1, 0]))
        #expect(received[b.identity.id] == Data([2, 0]))
        #expect(a.timeline.captions.map(\.text) == host.timeline.captions.map(\.text))
        #expect(a.timeline.captions.map(\.origin) == host.timeline.captions.map(\.origin))
        #expect(b.timeline.captions.map(\.text) == host.timeline.captions.map(\.text))
        #expect(b.timeline.captions.map(\.origin) == host.timeline.captions.map(\.origin))

        try late.join(descriptor: room, endpoint: endpoint, code: code)
        try await eventually { late.role == .joined && late.timeline.captions.count == 2 }
        #expect(late.timeline.captions.map(\.text) == host.timeline.captions.map(\.text))
        #expect(late.timeline.captions.map(\.origin) == host.timeline.captions.map(\.origin))
        host.clearTranscript()
        try await eventually { a.timeline.captions.isEmpty && b.timeline.captions.isEmpty && late.timeline.captions.isEmpty }
        host.publish(.init(id: "after-clear", source: .translation, text: "Again", startMilliseconds: 200, endMilliseconds: 300,
                           origin: .init(participantID: a.identity.id, name: "Simon", streamID: streamA)))
        try await eventually { a.timeline.captions.count == 1 && late.timeline.captions.count == 1 }
        a.requestMicrophone(false)
        try await eventually { a.participants.first(where: { $0.id == a.identity.id })?.microphone == .off }
        do {
            try await a.sendAudio(Data([0, 0]), streamID: streamA)
            Issue.record("Stopped microphones must not send audio")
        } catch { #expect(error as? NearbyError == .microphoneNotReady) }
        late.leave()
        try await eventually { host.participants.count == 3 }
        host.leave()
        try await eventually { a.role == .idle && b.role == .idle }
    }

    @Test @MainActor func incorrectCodeCannotReadTheRoom() async throws {
        let host = NearbyRoom(identity: .init(name: "Host"))
        let guest = NearbyRoom(identity: .init(name: "Guest"))
        defer { guest.leave(); host.leave() }
        try host.host(name: "Host", advertise: false)
        try await eventually { host.listeningPort != nil }
        let endpoint = NWEndpoint.hostPort(host: "::1", port: .init(rawValue: try #require(host.listeningPort))!)
        var wrong = try #require(host.code)
        wrong.replaceSubrange(wrong.startIndex...wrong.startIndex, with: wrong.first == "A" ? "B" : "A")
        try guest.join(descriptor: try #require(host.room), endpoint: endpoint, code: wrong)
        try await eventually(seconds: 16) { guest.role == .idle }
        #expect(host.participants.count == 1)
        #expect(guest.timeline.captions.isEmpty)
        #expect(guest.notice != nil)
    }

    @Test @MainActor func tvCoordinatesTwoMicrophonesWithoutDoingTranslation() async throws {
        let tv = NearbyRoom(identity: .init(name: "Apple TV"))
        let provider = NearbyRoom(identity: .init(name: "Translation phone"))
        let guest = NearbyRoom(identity: .init(name: "Guest"))
        let late = NearbyRoom(identity: .init(name: "Late reader"))
        defer { provider.leave(); guest.leave(); late.leave(); tv.leave() }
        try tv.host(name: "Apple TV", advertise: false, translationProviderRequired: true)
        tv.onAudio = { _, _, _ in Issue.record("The TV must not translate audio") }
        tv.onMicrophoneRequest = { _, _ in Issue.record("The TV must not open a transcriber") }
        try await eventually { tv.listeningPort != nil }
        let descriptor = try #require(tv.room)
        let code = try #require(tv.code)
        let endpoint = NWEndpoint.hostPort(host: "::1", port: .init(rawValue: try #require(tv.listeningPort))!)
        try provider.join(descriptor: descriptor, endpoint: endpoint, code: code)
        try guest.join(descriptor: descriptor, endpoint: endpoint, code: code)
        try await eventually { provider.role == .joined && guest.role == .joined }
        do {
            try await guest.startSharedMicrophone(canProvideTranslation: false)
            Issue.record("A guest without a key must not claim an empty translation role")
        } catch { #expect(error as? NearbyError == .translationRequired) }
        #expect(tv.translationProvider == nil)
        let cancelledStart = Task { try await guest.startSharedMicrophone(canProvideTranslation: true) }
        cancelledStart.cancel()
        do { try await cancelledStart.value; Issue.record("A cancelled start must not claim translation") }
        catch { #expect(error is CancellationError) }
        #expect(tv.translationProvider == nil)
        #expect(tv.participants.allSatisfy { $0.microphone == .off })
        var streams: [UUID: UUID] = [:]
        var received = Set<UUID>()
        provider.onMicrophoneRequest = { identity, enabled in
            let stream = enabled ? UUID() : nil
            streams[identity.id] = stream
            provider.setMicrophone(identity.id, state: enabled ? .live : .off, streamID: stream)
        }
        provider.onAudio = { participantID, streamID, samples in
            #expect(samples == Data([1, 0]))
            received.insert(participantID)
            provider.publish(.init(id: "caption", source: .translation, text: "TEST translated.", startMilliseconds: 0, endMilliseconds: 100,
                                   origin: .init(participantID: participantID, name: "Test microphone", streamID: streamID)))
        }
        try await provider.startSharedMicrophone(canProvideTranslation: true)
        try await eventually { provider.isTranslationProvider && guest.translationProvider?.id == provider.identity.id }
        try await guest.startSharedMicrophone(canProvideTranslation: false)
        try await eventually { provider.participants.filter { $0.microphone == .live }.count == 2 }
        let a = try #require(streams[guest.identity.id]); let b = try #require(streams[provider.identity.id])
        async let first: Void = guest.sendAudio(Data([1, 0]), streamID: a)
        async let second: Void = provider.sendAudio(Data([1, 0]), streamID: b)
        try await first; try await second
        try await eventually { tv.timeline.captions.count == 2 && guest.timeline.captions.count == 2 }
        #expect(received == [guest.identity.id, provider.identity.id])
        try late.join(descriptor: descriptor, endpoint: endpoint, code: code)
        try await eventually { late.role == .joined && late.timeline.captions.count == 2 && late.translationProvider != nil }
        provider.leave()
        try await eventually { tv.translationProvider == nil && guest.translationProvider == nil && guest.participants.allSatisfy { $0.microphone == .off } }
        #expect(tv.role == .hosting)
        late.provideTranslation(true)
        try await eventually { late.isTranslationProvider }
        tv.leave()
        try await eventually { guest.role == .idle && late.role == .idle }
    }

    @Test @MainActor func onlySelectedProviderMayControlTVTranslation() throws {
        let tv = NearbyRoom(identity: .init(name: "TV"))
        defer { tv.leave() }
        try tv.host(name: "TV", advertise: false, translationProviderRequired: true)
        let roomID = try #require(tv.room?.id)
        let provider = TestRoomChannel()
        let providerIdentity = RoomIdentity(name: "Provider")
        tv.acceptChannel(provider)
        provider.onPacket?(.hello(version: 1, roomID: roomID, identity: providerIdentity))
        provider.onPacket?(.translationOffer(true))
        #expect(tv.translationProvider == providerIdentity)
        let intruder = TestRoomChannel()
        let intruderIdentity = RoomIdentity(name: "Other guest")
        tv.acceptChannel(intruder)
        intruder.onPacket?(.hello(version: 1, roomID: roomID, identity: intruderIdentity))
        intruder.onPacket?(.translationOffer(true))
        #expect(tv.translationProvider == providerIdentity)
        intruder.onPacket?(.translationMicrophoneState(participantID: intruderIdentity.id, state: .live, streamID: UUID(), message: nil))
        #expect(intruder.closed)
        #expect(!tv.participants.contains { $0.id == intruderIdentity.id })
        #expect(tv.participants.allSatisfy { $0.microphone == .off })
        provider.onPacket?(.translationOffer(false))
        #expect(tv.translationProvider == nil)
        #expect(tv.role == .hosting)
    }
}

@MainActor private final class TestRoomChannel: RoomChannel {
    let id = UUID()
    var onPacket: ((RoomPacket) -> Void)?
    var onClose: (() -> Void)?
    var closed = false
    func start() { }
    func send(_ packet: RoomPacket) throws { }
    func close(notify: Bool) { closed = true; if notify { onClose?() } }
}

@MainActor private func eventually(seconds: Double = 6, _ predicate: () -> Bool) async throws {
    let deadline = ContinuousClock.now.advanced(by: .milliseconds(Int(seconds * 1_000)))
    while !predicate() {
        guard ContinuousClock.now < deadline else { throw NearbyError.timedOut }
        try await Task.sleep(for: .milliseconds(10))
    }
}
