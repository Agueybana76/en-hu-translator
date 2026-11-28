import Foundation

/// The host owns one OpenAI session for each active microphone. Audio from
/// different devices never gets mixed into the same interpreter input.
@MainActor
public final class RoomTranscriber {
    public let streamID = UUID()
    private let participant: RoomIdentity
    private let roomStartedAt: Date
    private let live: LiveConnection
    private var task: Task<Void, Never>?
    private var stopping = false
    private var ready = false
    public var onReady: (() -> Void)?
    public var onCaption: ((TranscriptFragment) -> Void)?
    public var onFailure: ((String) -> Void)?

    public init(participant: RoomIdentity, roomStartedAt: Date, connection: LiveConnection = LiveConnection()) {
        self.live = connection
        self.participant = participant
        self.roomStartedAt = roomStartedAt
    }

    public func start(apiKey: String) {
        task = Task { [self] in
            defer { live.tearDown() }
            do {
                try await live.connect(apiKey: apiKey)
                var offset = 0
                for try await event in live.events {
                    switch event {
                    case .started:
                        guard !stopping else { await live.requestClose(); continue }
                        offset = max(0, Int(Date.now.timeIntervalSince(roomStartedAt) * 1_000))
                        ready = true
                        onReady?()
                    case .transcript(let fragment):
                        guard ready else { continue }
                        onCaption?(.init(id: fragment.id, source: fragment.source, text: fragment.text,
                                         startMilliseconds: offset + fragment.startMilliseconds,
                                         endMilliseconds: offset + fragment.endMilliseconds,
                                         origin: .init(participantID: participant.id, name: participant.name, streamID: streamID)))
                    case .delegation(let id): try await live.declineDelegation(id)
                    default: break
                    }
                }
                if !stopping { onFailure?("This microphone's live session ended. Tap Start listening to reconnect.") }
            } catch {
                if !stopping { onFailure?(error.localizedDescription) }
            }
        }
    }

    public func send(_ samples: Data, streamID: UUID) async throws {
        guard ready, !stopping, streamID == self.streamID else { throw NearbyError.microphoneNotReady }
        try await live.sendAudio(samples)
    }

    public func stop() {
        guard !stopping else { return }
        stopping = true
        ready = false
        // Keep consuming the final close/usage event. LiveConnection bounds this
        // wait and reports a failure if the server never finalizes the session.
        Task { [live] in await live.requestClose() }
    }
}
