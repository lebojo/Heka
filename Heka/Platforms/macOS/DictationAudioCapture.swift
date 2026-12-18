import Accelerate
import AVFoundation

final class DictationUnsafeBox<Value>: @unchecked Sendable {
    let value: Value

    init(_ value: Value) { self.value = value }
}

final class DictationAudioCapture: @unchecked Sendable {
    private final class Converter: @unchecked Sendable {
        let converter: AVAudioConverter

        init(_ converter: AVAudioConverter) { self.converter = converter }

        func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
            let output = converter.outputFormat
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * output.sampleRate / buffer.format.sampleRate) + 32
            guard let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return nil }
            var supplied = false
            var error: NSError?
            let status = converter.convert(to: converted, error: &error) { _, inputStatus in
                if supplied {
                    inputStatus.pointee = .noDataNow
                    return nil
                }
                supplied = true
                inputStatus.pointee = .haveData
                return buffer
            }
            return status == .error || converted.frameLength == 0 ? nil : converted
        }
    }

    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private nonisolated(unsafe) var observer: (any NSObjectProtocol)?
    private nonisolated(unsafe) var isRunning = false

    private nonisolated(unsafe) var isStarting = false
    private nonisolated(unsafe) var changedWhileStarting = false

    func start(converting target: AVAudioFormat?, onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
               onLevel: @escaping @Sendable (Float) -> Void, onInterruption: @escaping @Sendable () -> Void) throws {
        try DictationStartRetry.run({ isRetry in
            try startOnce(converting: target, retrying: !isRetry, onBuffer: onBuffer, onLevel: onLevel, onInterruption: onInterruption)
        }, beforeRetry: stop)
    }

    private func startOnce(converting target: AVAudioFormat?, retrying: Bool, onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
                           onLevel: @escaping @Sendable (Float) -> Void, onInterruption: @escaping @Sendable () -> Void) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw DictationFailure.noInputDevice }
        var converter: Converter?
        if let target, target != format {
            guard let made = AVAudioConverter(from: format, to: target) else {
                throw DictationFailure.recognizerFailed(String(localized: "The microphone’s audio format isn’t supported."))
            }
            converter = Converter(made)
        }
        let conversion = converter
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            onLevel(Self.level(of: buffer))
            if let conversion {
                if let converted = conversion.convert(buffer) { onBuffer(converted) }
            } else {
                onBuffer(buffer)
            }
        }
        let observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            guard let self else { return }
            let isDuringStart = lock.withLock { () -> Bool in
                guard isStarting, retrying else { return false }
                changedWhileStarting = true
                return true
            }
            if !isDuringStart { onInterruption() }
        }
        lock.withLock {
            self.observer = observer
            isRunning = true
            isStarting = true
            changedWhileStarting = false
        }
        engine.prepare()
        do { try engine.start() } catch {
            lock.withLock { isStarting = false }
            stop()
            throw DictationFailure.recognizerFailed(error.localizedDescription)
        }
        let changed = lock.withLock { () -> Bool in
            isStarting = false
            return changedWhileStarting
        }
        if changed {
            stop()
            throw DictationStartRetry.ConfigurationChanged()
        }
    }

    func stop() {
        let (observer, wasRunning) = lock.withLock {
            defer {
                self.observer = nil
                isRunning = false
            }
            return (self.observer, isRunning)
        }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        guard wasRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    private static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(buffer.frameLength))
        return DictationMeter.level(rms: rms)
    }
}
