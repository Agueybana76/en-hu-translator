import AVFoundation
import Foundation
import TranslatorCore

@MainActor
final class AudioCapture {
    let engine = AVAudioEngine()
    private var hasTap = false
    private var continuation: AsyncThrowingStream<AudioChunk, Error>.Continuation?

    static func requestPermission() async -> Bool {
        #if os(iOS)
        return await AVAudioApplication.requestRecordPermission()
        #else
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
        #endif
    }

    func start() throws -> AsyncThrowingStream<AudioChunk, Error> {
        stop()
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement)
        try session.setActive(true)
        #endif
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        let converter = try PCM16Converter(inputFormat: format)
        // Stop with an explicit error instead of accumulating stale audio on a slow network.
        let stream = AsyncThrowingStream<AudioChunk, Error>.makeStream(bufferingPolicy: .bufferingOldest(24))
        continuation = stream.continuation
        input.installTap(onBus: 0, bufferSize: 4_096, format: format,
                         block: converter.makeInputTap(continuation: stream.continuation))
        hasTap = true
        do {
            engine.prepare()
            try engine.start()
        } catch { stop(); throw error }
        return stream.stream
    }

    func stop() {
        if hasTap {
            engine.inputNode.removeTap(onBus: 0)
            hasTap = false
        }
        engine.stop()
        continuation?.finish()
        continuation = nil
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}
