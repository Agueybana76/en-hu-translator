import AVFoundation
import Foundation

public struct AudioChunk: Sendable {
    public let samples: Data
    public let level: Float
}

/// Confined to AVAudioEngine's serial input-tap callback after construction.
/// AVAudioConverter keeps its resampling state between buffers.
public final class PCM16Converter: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let outputFormat: AVAudioFormat

    public init(inputFormat: AVAudioFormat) throws {
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
              let output = AVAudioFormat(commonFormat: .pcmFormatInt16,
                                         sampleRate: LiveProtocol.sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inputFormat, to: output) else {
            throw AudioCaptureError.noMicrophone
        }
        self.outputFormat = output
        self.converter = converter
        converter.downmix = true
    }

    /// AVAudioEngine invokes this on its audio thread. Create it outside any
    /// actor context: an inline tap in a @MainActor method inherits that actor
    /// and traps when the Objective-C audio engine calls it from another thread.
    /// The engine must invoke this converter serially, as it does for an input tap.
    public nonisolated func makeInputTap(
        continuation: AsyncThrowingStream<AudioChunk, Error>.Continuation
    ) -> @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void {
        { [self] buffer, _ in
            do {
                if let chunk = try convert(buffer) {
                    if case .dropped = continuation.yield(chunk) {
                        continuation.finish(throwing: AudioCaptureError.streamTooSlow)
                    }
                }
            } catch { continuation.finish(throwing: error) }
        }
    }

    public func convert(_ buffer: AVAudioPCMBuffer) throws -> AudioChunk? {
        guard buffer.frameLength > 0 else { return nil }
        let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) *
                                             outputFormat.sampleRate / buffer.format.sampleRate)) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
            throw AudioCaptureError.conversionFailed
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, error == nil else { throw AudioCaptureError.conversionFailed }
        guard output.frameLength > 0, let samples = output.int16ChannelData?[0] else { return nil }
        let count = Int(output.frameLength)
        var sum: Float = 0
        for index in 0..<count {
            let value = Float(samples[index]) / 32_768
            sum += value * value
        }
        let decibels = 20 * log10(max(sqrt(sum / Float(count)), 0.000_01))
        let level = min(max((decibels + 55) / 45, 0), 1)
        // Apple devices are little-endian. Output is raw mono Int16, with no WAV header.
        return AudioChunk(samples: Data(bytes: samples, count: count * 2), level: level)
    }
}

public enum AudioCaptureError: LocalizedError, Sendable {
    case noMicrophone, permissionDenied, conversionFailed, streamTooSlow, microphoneChanged
    public var errorDescription: String? {
        switch self {
        case .noMicrophone: "No microphone is available. Connect a microphone and try again."
        case .permissionDenied: "Microphone access is off. Allow Family Translator in System Settings, then try again."
        case .conversionFailed: "The microphone audio could not be read. Please start again."
        case .streamTooSlow: "The connection could not keep up with the microphone. Please try again on a stronger connection."
        case .microphoneChanged: "The microphone changed or was interrupted. Please start listening again."
        }
    }
}
