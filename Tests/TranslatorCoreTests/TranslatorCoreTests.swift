import AVFoundation
import Foundation
import Testing
@testable import TranslatorCore

@Test func usesCurrentLiveProtocolAndDisablesStoredRecordings() throws {
    let data = Data(try LiveProtocol.startMessage().utf8)
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let session = try #require(json["session"] as? [String: Any])
    #expect(json["type"] as? String == "session.start")
    #expect(session["model"] as? String == "gpt-live-1.1")
    #expect(session["store"] as? Bool == false)
    #expect(session["delegation"] == nil)
    #expect(session["output_modalities"] == nil) // Not a GPT-Live field.
    let audio = try #require(session["audio"] as? [String: Any])
    let format = try #require(audio["format"] as? [String: Any])
    #expect(format["rate"] as? Int == 24_000)
    #expect(format["type"] as? String == "audio/pcm")
    #expect(LiveProtocol.endpoint.query == nil)
}

@Test func audioPayloadPreservesPCMBytes() throws {
    let bytes = Data([0, 0, 255, 127, 0, 128])
    let json = try #require(JSONSerialization.jsonObject(with: Data(LiveProtocol.audioMessage(bytes).utf8)) as? [String: String])
    #expect(json["type"] == "session.input_audio.append")
    #expect(Data(base64Encoded: try #require(json["audio"])) == bytes)
}

@Test func decodesBothIndependentTranscriptStreams() throws {
    for (kind, source) in [("input", TranscriptSource.original), ("output", .translation)] {
        let json = """
        {"type":"session.\(kind)_transcript.delta","event_id":"e1","delta":" Szia!","start_ms":120,"end_ms":500}
        """
        let event = try LiveEvent.decode(Data(json.utf8))
        #expect(event == .transcript(.init(id: "e1", source: source, text: " Szia!", startMilliseconds: 120, endMilliseconds: 500)))
    }
}

@Test func rejectsMalformedTranscriptTiming() {
    #expect(throws: (any Error).self) {
        try LiveEvent.decode(Data(#"{"type":"session.input_transcript.delta","delta":"x","start_ms":500,"end_ms":12}"#.utf8))
    }
}

@Test func discardsAudioAndUnknownEvents() throws {
    #expect(try LiveEvent.decode(Data(#"{"type":"session.output_audio.delta","delta":"AAAA"}"#.utf8)) == .ignored)
    #expect(try LiveEvent.decode(Data(#"{"type":"new.server.event","something":42}"#.utf8)) == .ignored)
}

private func fragment(_ id: String, _ text: String, _ time: Int, source: TranscriptSource = .original) -> TranscriptFragment {
    .init(id: id, source: source, text: text, startMilliseconds: time, endMilliseconds: time + 100)
}

@Test func ordersLateFragmentsAndPreservesWhitespaceAndRepetition() {
    var timeline = CaptionTimeline()
    timeline.beginSession()
    timeline.append(fragment("b", " very", 100))
    timeline.append(fragment("c", " very happy.", 200))
    timeline.append(fragment("a", "I'm", 0))
    timeline.append(fragment("b", " very", 100))
    #expect(timeline.captions.count == 1)
    #expect(timeline.captions.first?.text == "I'm very very happy.")
}

@Test func overlappingStreamsNeverJoinIntoOneCaption() {
    var timeline = CaptionTimeline()
    timeline.append(fragment("in1", "Szeretnék", 0))
    timeline.append(fragment("out1", "I would", 100, source: .translation))
    timeline.append(fragment("in2", " egy csésze teát.", 120))
    timeline.append(fragment("out2", " like a cup of tea.", 200, source: .translation))
    #expect(timeline.captions.count == 2)
    #expect(timeline.captions.first(where: { $0.source == .original })?.language == .hungarian)
    #expect(timeline.captions.first(where: { $0.source == .translation })?.language == .english)
}

@Test func sentenceAndSessionBoundariesStaySeparate() {
    var timeline = CaptionTimeline()
    timeline.append(fragment("a", "Hello.", 0))
    timeline.append(fragment("b", " How are you?", 200))
    timeline.beginSession()
    timeline.append(fragment("a", "Sziasztok!", 0))
    #expect(timeline.captions.count == 3)
    #expect(timeline.captions.last?.text == "Sziasztok!")
    #expect(timeline.captions.last?.session != timeline.captions.first?.session)
}

@Test func capsHistoryAndClearRemovesTranscript() {
    var timeline = CaptionTimeline(capacity: 3)
    for index in 0..<8 { timeline.append(fragment("\(index)", "Word \(index).", index * 2_000)) }
    #expect(timeline.captions.count == 3)
    #expect(timeline.trimmed)
    #expect(!timeline.plainText.contains("Word 0"))
    timeline.clear()
    #expect(timeline.captions.isEmpty)
    #expect(!timeline.trimmed)
    #expect(timeline.plainText.isEmpty)
}

@Test func convertsStereo48kIntoMono24kPCM() throws {
    let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false))
    let converter = try PCM16Converter(inputFormat: format)
    let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800))
    input.frameLength = 4_800
    let channels = try #require(input.floatChannelData)
    for channel in 0..<2 {
        for index in 0..<4_800 { channels[channel][index] = sin(Float(index) * .pi * 2 * 440 / 48_000) * 0.25 }
    }
    let converted = try converter.convert(input)
    let output = try #require(converted)
    #expect(output.samples.count.isMultiple(of: 2))
    // The first buffer includes the resampler's priming delay. Subsequent calls must
    // retain its state and sustain 24,000 output samples per second.
    var totalBytes = output.samples.count
    for _ in 1..<10 {
        let next = try converter.convert(input)
        totalBytes += try #require(next).samples.count
    }
    #expect((47_000...48_000).contains(totalBytes))
    #expect(output.level > 0.5 && output.level <= 1)
    #expect(output.samples.prefix(4) != Data("RIFF".utf8))
}

@Test func silenceProducesSilentPCM() throws {
    let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24_000, channels: 1, interleaved: false))
    let converter = try PCM16Converter(inputFormat: format)
    let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2_400))
    input.frameLength = 2_400
    let channel = try #require(input.floatChannelData?[0])
    for index in 0..<2_400 { channel[index] = 0 }
    let converted = try converter.convert(input)
    let output = try #require(converted)
    #expect(output.samples.allSatisfy { $0 == 0 })
    #expect(output.level == 0)
}

@Test @MainActor func microphoneTapCreatedOnMainActorRunsOnAudioThread() async throws {
    let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                          sampleRate: 48_000, channels: 2, interleaved: false))
    let converter = try PCM16Converter(inputFormat: format)
    let stream = AsyncThrowingStream<AudioChunk, Error>.makeStream(bufferingPolicy: .bufferingOldest(24))
    // The UI installs the tap on MainActor, but AVAudioEngine calls it off that actor.
    let callback = converter.makeInputTap(continuation: stream.continuation)
    try await Task.detached {
        dispatchPrecondition(condition: .notOnQueue(.main))
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800))
        input.frameLength = 4_800
        let channels = try #require(input.floatChannelData)
        for channel in 0..<2 {
            for index in 0..<4_800 {
                channels[channel][index] = sin(Float(index) * .pi * 2 * 440 / 48_000) * 0.25
            }
        }
        for index in 0..<10 {
            callback(input, AVAudioTime(sampleTime: Int64(index * 4_800), atRate: 48_000))
        }
        stream.continuation.finish()
    }.value
    var chunks: [AudioChunk] = []
    for try await chunk in stream.stream { chunks.append(chunk) }
    #expect(chunks.count == 10)
    #expect((47_000...48_000).contains(chunks.reduce(0) { $0 + $1.samples.count }))
    #expect(chunks.allSatisfy { $0.level > 0.5 && $0.level <= 1 })
}

@Test @MainActor func microphoneTapReportsBackpressureWithoutCrashing() async throws {
    let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                          sampleRate: 24_000, channels: 1, interleaved: false))
    let converter = try PCM16Converter(inputFormat: format)
    let stream = AsyncThrowingStream<AudioChunk, Error>.makeStream(bufferingPolicy: .bufferingOldest(1))
    let callback = converter.makeInputTap(continuation: stream.continuation)
    try await Task.detached {
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2_400))
        input.frameLength = 2_400
        let channel = try #require(input.floatChannelData?[0])
        channel.initialize(repeating: 0, count: 2_400)
        callback(input, AVAudioTime(sampleTime: 0, atRate: 24_000))
        callback(input, AVAudioTime(sampleTime: 2_400, atRate: 24_000))
    }.value
    do {
        for try await _ in stream.stream { }
        Issue.record("Expected microphone backpressure to end the stream")
    } catch {
        #expect(error as? AudioCaptureError == .streamTooSlow)
    }
}

@MainActor private final class FakeSocket: LiveSocket {
    private var queued: [Data] = []
    private var pending: CheckedContinuation<Data, Error>?
    var sent: [String] = []
    var isClosed = false
    func send(_ text: String) async throws { sent.append(text) }
    func receive() async throws -> Data {
        if !queued.isEmpty { return queued.removeFirst() }
        if isClosed { throw ConnectionFailure.unavailable }
        return try await withCheckedThrowingContinuation { pending = $0 }
    }
    func close() {
        isClosed = true
        let continuation = pending
        pending = nil
        continuation?.resume(throwing: ConnectionFailure.unavailable)
    }
    func emit(_ json: String) {
        let data = Data(json.utf8)
        if let continuation = pending {
            pending = nil
            continuation.resume(returning: data)
        } else { queued.append(data) }
    }
}

@MainActor private func waitUntil(_ predicate: () -> Bool) async {
    for _ in 0..<200 {
        if predicate() { return }
        try? await Task.sleep(for: .milliseconds(1))
    }
}

@Test @MainActor func waitsForSessionStartedAndFinalizesGracefully() async throws {
    let socket = FakeSocket()
    let connection = LiveConnection(socket: socket)
    defer { connection.tearDown() }
    try await connection.connect(apiKey: "unused-test-key")
    try await connection.sendAudio(Data([0, 0]))
    #expect(socket.sent.count == 1)
    socket.emit(#"{"type":"session.started","session":{"id":"test"}}"#)
    await waitUntil { connection.started }
    try await connection.sendAudio(Data([0, 0]))
    #expect(socket.sent.count == 2)
    await connection.requestClose()
    #expect(!connection.finalized)
    #expect(!socket.isClosed)
    try await connection.sendAudio(Data([0, 0]))
    #expect(socket.sent.count == 3) // Only start, first audio, and close.
    socket.emit(#"{"type":"session.closed","reason":"close_requested","usage":{"seconds":3.25}}"#)
    var events: [LiveEvent] = []
    for try await event in connection.events { events.append(event) }
    #expect(connection.finalized)
    #expect(events.last == .closed(reason: "close_requested", seconds: 3.25))
}

@Test @MainActor func reportsUnconfirmedCloseInsteadOfPretendingItFinalized() async throws {
    let socket = FakeSocket()
    let connection = LiveConnection(socket: socket, closeTimeout: .milliseconds(20))
    defer { connection.tearDown() }
    try await connection.connect(apiKey: "unused-test-key")
    socket.emit(#"{"type":"session.started","session":{"id":"test"}}"#)
    await waitUntil { connection.started }
    await connection.requestClose()
    do {
        for try await _ in connection.events { }
        Issue.record("Expected finalization failure")
    } catch {
        #expect(error as? ConnectionFailure == .finalizationUnconfirmed)
    }
    #expect(!connection.finalized)
    #expect(socket.isClosed)
}

@Test @MainActor func rejectsInvalidKeysWithoutShowingServerSecrets() async throws {
    let socket = FakeSocket()
    let connection = LiveConnection(socket: socket)
    defer { connection.tearDown() }
    try await connection.connect(apiKey: "unused-test-key")
    socket.emit(#"{"type":"error","error":{"code":"invalid_api_key","message":"The key sk-secret is invalid"}}"#)
    do {
        for try await _ in connection.events { }
        Issue.record("Expected authentication failure")
    } catch {
        #expect(error as? ConnectionFailure == .authentication)
        #expect(!error.localizedDescription.contains("sk-secret"))
    }
}

@Test @MainActor func roomMicrophonesKeepIndependentSessionsAndCaptionClocks() async throws {
    let socketA = FakeSocket()
    let socketB = FakeSocket()
    let liveA = LiveConnection(socket: socketA)
    let liveB = LiveConnection(socket: socketB)
    let identityA = RoomIdentity(name: "Anna")
    let identityB = RoomIdentity(name: "Simon")
    let start = Date.now.addingTimeInterval(-5)
    let a = RoomTranscriber(participant: identityA, roomStartedAt: start, connection: liveA)
    let b = RoomTranscriber(participant: identityB, roomStartedAt: start, connection: liveB)
    defer { a.stop(); b.stop(); liveA.tearDown(); liveB.tearDown() }
    var captions: [TranscriptFragment] = []
    var readyCount = 0
    var failures: [String] = []
    a.onReady = { readyCount += 1 }
    b.onReady = { readyCount += 1 }
    a.onCaption = { captions.append($0) }
    b.onCaption = { captions.append($0) }
    a.onFailure = { failures.append($0) }
    b.onFailure = { failures.append($0) }
    a.start(apiKey: "unused-test-key")
    b.start(apiKey: "unused-test-key")
    await waitUntil { socketA.sent.count == 1 && socketB.sent.count == 1 }
    socketA.emit(#"{"type":"session.started","session":{"id":"a"}}"#)
    socketB.emit(#"{"type":"session.started","session":{"id":"b"}}"#)
    await waitUntil { readyCount == 2 }
    #expect(readyCount == 2)
    try await a.send(Data([1, 0]), streamID: a.streamID)
    try await b.send(Data([2, 0]), streamID: b.streamID)
    #expect(socketA.sent.count == 2 && socketB.sent.count == 2)
    let event = #"{"type":"session.output_transcript.delta","event_id":"same","delta":"Hello","start_ms":100,"end_ms":200}"#
    socketA.emit(event)
    socketB.emit(event)
    await waitUntil { captions.count == 2 }
    #expect(Set(captions.compactMap { $0.origin?.participantID }) == Set([identityA.id, identityB.id]))
    #expect(Set(captions.compactMap { $0.origin?.streamID }).count == 2)
    #expect(captions.allSatisfy { (5_100...7_000).contains($0.startMilliseconds) && $0.endMilliseconds - $0.startMilliseconds == 100 })
    a.stop()
    await waitUntil { socketA.sent.last == LiveProtocol.closeMessage() }
    socketA.emit(#"{"type":"session.closed","reason":"close_requested"}"#)
    await waitUntil { socketA.isClosed }
    #expect(socketA.isClosed)
    #expect(!socketB.isClosed)
    try await b.send(Data([3, 0]), streamID: b.streamID)
    #expect(socketB.sent.count == 3)
    #expect(failures.isEmpty)
}
