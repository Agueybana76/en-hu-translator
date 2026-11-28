import AVFoundation
import Combine
import Foundation
import Observation
import TranslatorCore

enum ListeningState: Equatable {
    case idle, connecting, listening, reconnecting(Int), stopping
    var isRunning: Bool { self != .idle && self != .stopping }
    var title: String {
        switch self {
        case .idle: "Ready when you are"
        case .connecting: "Connecting…"
        case .listening: "Listening to both languages"
        case .reconnecting: "Reconnecting…"
        case .stopping: "Finishing session…"
        }
    }
}

@MainActor @Observable
final class SessionController {
    private(set) var state: ListeningState = .idle
    private(set) var timeline = CaptionTimeline()
    private(set) var microphoneLevel: Float = 0
    private(set) var sessionStartedAt: Date?
    private(set) var usageSeconds: Double = 0
    private(set) var hasAPIKey = false
    var notice: String?
    var errorMessage: String?
    var showingSettings = false
    var showingNearby = false
    var pendingInvitation: RoomInvitation?
    var followLive = true
    let isDemo: Bool
    let nearby = NearbyController()

    var displayTimeline: CaptionTimeline { nearby.room.role.isActive ? nearby.room.timeline : timeline }
    var displayState: ListeningState { nearby.room.role.isActive ? nearby.state : state }
    var displayMicrophoneLevel: Float { nearby.room.role.isActive ? nearby.microphoneLevel : microphoneLevel }
    var displayStartedAt: Date? { nearby.room.role.isActive ? nearby.sessionStartedAt : sessionStartedAt }
    var displayError: String? { nearby.errorMessage ?? errorMessage }
    var displayNotice: String? { nearby.room.notice ?? notice }
    var canClearConversation: Bool { !nearby.room.role.isActive || nearby.room.role == .hosting }
    var canEditKey: Bool { state == .idle && (!nearby.room.role.isActive || (nearby.room.role == .joined && !nearby.room.isTranslationProvider)) }
    var needsTranslationSetup: Bool {
        nearby.room.role == .joined && nearby.room.room?.translationProviderRequired == true && nearby.room.translationProvider == nil
    }
    var startButtonTitle: String {
        needsTranslationSetup ? (hasAPIKey ? "Start translating" : "Set up translation") : "Start listening"
    }

    @ObservationIgnored private let keyStore = APIKeyStore()
    @ObservationIgnored private let audio = AudioCapture()
    @ObservationIgnored private let awake = AwakeKeeper()
    @ObservationIgnored private var connection: LiveConnection?
    @ObservationIgnored private var sessionTask: Task<Void, Never>?
    @ObservationIgnored private var audioTask: Task<Void, Never>?
    @ObservationIgnored private var wantsToListen = false
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var observers: Set<AnyCancellable> = []

    init() {
        #if DEBUG
        isDemo = ProcessInfo.processInfo.arguments.contains("--demo") || ProcessInfo.processInfo.arguments.contains("--demo-room")
        #else
        isDemo = false
        #endif
        if isDemo {
            populateDemo()
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--demo-room") {
                nearby.startDemoRoom()
                showingNearby = true
            }
            #endif
        } else {
            do { hasAPIKey = !(try keyStore.load()).isEmpty }
            catch { errorMessage = error.localizedDescription }
        }

        NotificationCenter.default.publisher(for: .AVAudioEngineConfigurationChange, object: audio.engine)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.state == .listening else { return }
                    self.stop(message: AudioCaptureError.microphoneChanged.localizedDescription)
                }
            }.store(in: &observers)
        #if os(iOS)
        NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.state == .listening else { return }
                    self.stop(message: "Listening paused because the microphone was interrupted. Tap Start to continue.")
                }
            }.store(in: &observers)
        #endif
    }

    func savedKey() -> String {
        do { return try keyStore.load() }
        catch { errorMessage = error.localizedDescription; return "" }
    }

    func openInvitation(_ url: URL) {
        guard let invitation = RoomInvitation(url: url) else { return }
        pendingInvitation = invitation
        showingSettings = false
        showingNearby = true
    }

    func saveKey(_ key: String) throws {
        try keyStore.save(key)
        hasAPIKey = !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func start() {
        if nearby.room.role.isActive {
            if needsTranslationSetup && !hasAPIKey { showingSettings = true }
            else { nearby.startMicrophone() }
            return
        }
        guard state == .idle else { return }
        guard !isDemo else { return }
        guard hasAPIKey else { showingSettings = true; return }
        wantsToListen = true
        awake.setEnabled(true)
        notice = nil
        errorMessage = nil
        state = .connecting
        sessionStartedAt = nil
        usageSeconds = 0
        generation = UUID()
        let current = generation
        sessionTask = Task { [weak self] in await self?.run(generation: current) }
    }

    func stop(message: String? = nil) {
        if nearby.room.role.isActive { nearby.stopMicrophone(); return }
        wantsToListen = false
        if let message { notice = message }
        stopMicrophone()
        guard state != .idle else { return }
        state = .stopping
        if let connection {
            Task { await connection.requestClose() }
        } else {
            sessionTask?.cancel()
            state = .idle
        }
    }

    func clear() {
        if nearby.room.role == .hosting { nearby.room.clearTranscript() }
        else if !nearby.room.role.isActive { timeline.clear() }
    }

    func dismissMessage() {
        errorMessage = nil
        notice = nil
        nearby.errorMessage = nil
        nearby.room.notice = nil
    }

    func stopAll() {
        nearby.leave()
        stop()
    }

    func enteredBackground() {
        if nearby.room.role.isActive || nearby.room.role == .joining {
            nearby.leave(message: "The nearby room closed because this app went into the background. Rejoin to continue.")
        }
        if state.isRunning { stop(message: "Listening paused while the app was in the background. Tap Start to continue.") }
    }

    private func run(generation current: UUID) async {
        defer {
            if current == generation {
                wantsToListen = false
                stopMicrophone()
                connection?.tearDown()
                connection = nil
                state = .idle
            }
        }
        let permitted = await AudioCapture.requestPermission()
        guard current == generation, wantsToListen, !Task.isCancelled else { return }
        guard permitted else {
            errorMessage = AudioCaptureError.permissionDenied.localizedDescription
            return
        }
        let key: String
        do { key = try keyStore.load() }
        catch { errorMessage = error.localizedDescription; return }
        var retries = 0
        while wantsToListen, !Task.isCancelled {
            let live = LiveConnection()
            connection = live
            do {
                try await live.connect(apiKey: key)
                var closeReason: String?
                for try await event in live.events {
                    switch event {
                    case .started:
                        if !wantsToListen { await live.requestClose(); continue }
                        timeline.beginSession()
                        let chunks = try audio.start()
                        awake.setEnabled(true)
                        state = .listening
                        if sessionStartedAt == nil { sessionStartedAt = .now }
                        audioTask = Task { [weak self] in
                            do {
                                for try await chunk in chunks {
                                    guard !Task.isCancelled else { break }
                                    self?.microphoneLevel = chunk.level
                                    try await live.sendAudio(chunk.samples)
                                }
                            } catch {
                                guard !Task.isCancelled else { return }
                                live.fail(error)
                            }
                        }
                    case .transcript(let fragment): timeline.append(fragment)
                    case .usage(let seconds): usageSeconds = seconds
                    case .closed(let reason, let seconds):
                        closeReason = reason
                        if let seconds { usageSeconds = seconds }
                    case .delegation(let id): try await live.declineDelegation(id)
                    default: break
                    }
                }
                stopMicrophone()
                live.tearDown()
                connection = nil
                guard wantsToListen else { return }
                if closeReason == "expired" {
                    state = .reconnecting(0)
                    notice = "Starting a fresh live session. Speech during reconnection may be missed."
                    continue
                }
                if closeReason == "content" {
                    errorMessage = "OpenAI ended this session. Tap Start to begin a new conversation."
                    return
                }
                throw ConnectionFailure.interrupted
            } catch {
                stopMicrophone()
                live.tearDown()
                connection = nil
                guard wantsToListen else {
                    if error as? ConnectionFailure == .finalizationUnconfirmed { notice = error.localizedDescription }
                    return
                }
                let failure = error as? ConnectionFailure
                if failure?.canRetry == true, retries < 3 {
                    retries += 1
                    state = .reconnecting(retries)
                    notice = "Connection interrupted. Reconnecting (\(retries)/3)… Speech during this gap may be missed."
                    do { try await Task.sleep(for: .seconds(1 << retries)) }
                    catch { return }
                } else {
                    errorMessage = error.localizedDescription
                    return
                }
            }
        }
    }

    private func stopMicrophone() {
        audioTask?.cancel()
        audioTask = nil
        audio.stop()
        microphoneLevel = 0
        // Keep the screen awake through connection setup and brief retries too.
        // Stop and the final cleanup clear wantsToListen before reaching here.
        awake.setEnabled(wantsToListen)
    }

    private func populateDemo() {
        timeline.beginSession()
        let samples: [(TranscriptSource, String, Int)] = [
            (.original, "Nagyon örülünk, hogy végre itt lehetünk nálatok!", 0),
            (.translation, "We're so happy to finally be here with you!", 600),
            (.original, "It's lovely to have you here. Would you like a cup of tea?", 5_000),
            (.translation, "Örülünk, hogy itt vagytok. Kértek egy csésze teát?", 5_600),
            (.original, "Igen, köszönöm! Milyen szép a kertetek.", 11_000),
            (.translation, "Yes, thank you! Your garden is so beautiful.", 11_600)
        ]
        for (index, sample) in samples.enumerated() {
            timeline.append(.init(id: "demo-\(index)", source: sample.0, text: sample.1,
                                  startMilliseconds: sample.2, endMilliseconds: sample.2 + 2_000))
        }
        notice = "Preview · Example captions. The microphone is off and no API connection is made."
    }
}
