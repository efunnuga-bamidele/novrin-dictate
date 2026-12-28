import AVFoundation

/// The real microphone. The engine is made when the key goes down and thrown away when it goes up: this is the only place in the app that can listen.
@MainActor public final class Microphone: SoundSource {
    public enum Failure: LocalizedError {
        case none
        public var errorDescription: String? { "No microphone was found. Choose one in System Settings, Sound, Input." }
    }

    private var engine: AVAudioEngine?
    private var feed: AsyncStream<Sound>.Continuation?
    private var observer: NSObjectProtocol?

    public init() {}

    public func start(level: @escaping @Sendable (Float) -> Void, ended: @escaping @MainActor @Sendable () -> Void) throws -> AsyncStream<Sound> {
        stop()
        guard AVCaptureDevice.default(for: .audio) != nil else { throw Failure.none }
        let engine = AVAudioEngine()
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.none }
        let (stream, feed) = AsyncStream.makeStream(of: Sound.self)
        engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: format, block: Self.tap(feed, level))
        self.engine = engine
        self.feed = feed
        // Another microphone was chosen, or this one was pulled out: the engine has stopped by itself
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { _ in MainActor.assumeIsolated { ended() } }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            stop()
            throw error
        }
        return stream
    }

    public func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        feed?.finish()
        feed = nil
    }

    /// Runs on the sound system's own thread, so it must not belong to the main actor.
    private nonisolated static func tap(_ feed: AsyncStream<Sound>.Continuation, _ level: @escaping @Sendable (Float) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in
            guard let copy = copy(buffer) else { return }
            feed.yield(Sound(copy))
            level(loudness(copy))
        }
    }

    /// The engine may use its buffer again.
    nonisolated static func copy(_ b: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let new = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: b.frameLength) else { return nil }
        new.frameLength = b.frameLength
        let from = UnsafeMutableAudioBufferListPointer(b.mutableAudioBufferList), to = UnsafeMutableAudioBufferListPointer(new.mutableAudioBufferList)
        for (f, t) in zip(from, to) { if let source = f.mData, let target = t.mData { memcpy(target, source, Int(min(f.mDataByteSize, t.mDataByteSize))) } }
        return new
    }

    nonisolated static func loudness(_ b: AVAudioPCMBuffer) -> Float {
        guard let samples = b.floatChannelData?[0], b.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(b.frameLength) { sum += samples[i * b.stride] * samples[i * b.stride] }
        let decibels = 10 * log10(max(sum / Float(b.frameLength), 1e-10))
        return min(max((decibels + 55) / 45, 0), 1)
    }
}
