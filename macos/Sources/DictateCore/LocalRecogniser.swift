import AVFoundation
import Speech

/// Apple's recognisers, only those that work on this Mac. Which one and why: docs/design.md.
public struct LocalRecogniser: Recogniser {
    public enum Failure: LocalizedError {
        case notHere
        public var errorDescription: String? { "macOS cannot understand this language on your Mac itself, so Dictate does not listen." }
    }

    public init() {}

    static func tag(_ l: Locale) -> String { l.identifier(.bcp47) }

    public func languages() async -> [String] {
        var found: Set<String> = []
        if #available(macOS 26, *) {
            found.formUnion(await DictationTranscriber.installedLocales.map(Self.tag))
            if SpeechTranscriber.isAvailable { found.formUnion(await SpeechTranscriber.installedLocales.map(Self.tag)) }
        } else {
            found.formUnion(SFSpeechRecognizer.supportedLocales().filter { SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition == true }.map(Self.tag))
        }
        return found.sorted()
    }

    public func hear(_ sound: AsyncStream<Sound>, language: String, hints: [String]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { out in
            let work = Task {
                do {
                    let tell: @Sendable (String) -> Void = { out.yield($0) }
                    if #available(macOS 26, *) { try await analyse(sound, language, hints, tell) } else { try await Self.recognise(sound, language, hints, tell) }
                    out.finish()
                } catch { out.finish(throwing: error) }
            }
            out.onTermination = { _ in work.cancel() }
        }
    }

    // MARK: macOS 26 and newer

    @available(macOS 26, *)
    private func analyse(_ sound: AsyncStream<Sound>, _ language: String, _ hints: [String], _ tell: @escaping @Sendable (String) -> Void) async throws {
        func installed(_ all: [Locale]) -> Locale? { all.first { Self.tag($0) == language } }
        if SpeechTranscriber.isAvailable, let locale = installed(await SpeechTranscriber.installedLocales) {
            let t = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
            try await run(t, sound, hints, tell) { String($0.text.characters) }
        } else if let locale = installed(await DictationTranscriber.installedLocales) {
            let t = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults], attributeOptions: [])
            try await run(t, sound, hints, tell) { String($0.text.characters) }
        } else { throw Failure.notHere }
    }

    @available(macOS 26, *)
    private func run<M: SpeechModule>(_ module: M, _ sound: AsyncStream<Sound>, _ hints: [String], _ tell: @escaping @Sendable (String) -> Void, text: @escaping @Sendable (M.Result) -> String) async throws {
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { throw Failure.notHere }
        let analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: .userInitiated, modelRetention: .lingering))
        let context = AnalysisContext()
        context.contextualStrings[.general] = Array(hints.prefix(100))
        try await analyzer.setContext(context)
        let reading = Task {
            var pieces = Pieces()
            for try await result in module.results {
                pieces.add(text(result), final: result.isFinal)
                tell(pieces.text)
            }
        }
        let (input, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        do {
            try await analyzer.start(inputSequence: input)
            let converter = Converter(to: format)
            var any = false
            for await s in sound { if let b = try converter.convert(s.buffer) { feed.yield(AnalyzerInput(buffer: b)); any = true } }
            feed.finish()
            try Task.checkCancellation()
            // Without any sound the line after this one would wait forever
            guard any else {
                reading.cancel()
                return await analyzer.cancelAndFinishNow()
            }
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            try await reading.value
        } catch {
            feed.finish()
            reading.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }

    // MARK: macOS 14 and 15

    private static func recognise(_ sound: AsyncStream<Sound>, _ language: String, _ hints: [String], _ tell: @escaping @Sendable (String) -> Void) async throws {
        // Without the second check macOS would quietly use Apple's servers
        guard let recogniser = SFSpeechRecognizer(locale: Locale(identifier: language)), tag(recogniser.locale) == language, recogniser.supportsOnDeviceRecognition else { throw Failure.notHere }
        // Only appended to from here on, which Apple allows from any thread
        nonisolated(unsafe) let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.contextualStrings = Array(hints.prefix(100))
        let (results, feed) = AsyncThrowingStream.makeStream(of: (text: String, ends: Bool, final: Bool).self)
        let task = recogniser.recognitionTask(with: request) { result, error in
            if let result { feed.yield((result.bestTranscription.formattedString, result.speechRecognitionMetadata != nil, result.isFinal)) }
            if let error { feed.finish(throwing: error) } else if result?.isFinal == true { feed.finish() }
        }
        defer { task.cancel() }
        let feeding = Task {
            for await s in sound { request.append(s.buffer) }
            request.endAudio()
        }
        defer { feeding.cancel() }
        var pieces = Pieces()
        for try await r in results {
            pieces.addWhole(r.text, ends: r.ends || r.final)
            tell(pieces.text)
        }
    }
}

/// Puts the parts of what was heard together.
struct Pieces {
    private var fixed = "", open = ""
    /// Used by `addWhole` only.
    private var shown: String?
    var text: String { (shown ?? fixed + open).trimmingCharacters(in: .whitespaces) }

    private static func join(_ a: String, _ b: String) -> String {
        guard let last = a.last, let first = b.first, !last.isWhitespace, !first.isWhitespace, !",.!?;:".contains(first) else { return a + b }
        return a + " " + b
    }

    /// A final part stays; one that is not final takes the place of the one before it.
    mutating func add(_ s: String, final: Bool) {
        if final { fixed += s; open = "" } else { open = s }
    }

    /// The older recogniser repeats everything since its last pause, or since the start; which of the two differs between versions of macOS.
    mutating func addWhole(_ s: String, ends: Bool) {
        if s.isEmpty { return }
        // Compared by words alone, since commas and capitals still change. One equal word proves nothing: “No. No, I will stay.”
        func words(_ s: String) -> [String] { s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        let before = words(fixed)
        let whole = before.count > 1 && words(s).starts(with: before) ? s : Self.join(fixed, s)
        if ends { fixed = whole; open = ""; shown = whole } else { shown = whole }
    }
}

/// From the microphone's kind of sound to the recogniser's.
final class Converter {
    private let format: AVAudioFormat
    private var converter: AVAudioConverter?

    init(to format: AVAudioFormat) { self.format = format }

    func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer? {
        guard buffer.frameLength > 0 else { return nil }
        if buffer.format == format { return buffer }
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            converter?.primeMethod = .none
            converter?.downmix = true
        }
        let room = AVAudioFrameCount((Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate).rounded(.up)) + 32
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { throw LocalRecogniser.Failure.notHere }
        var problem: NSError?
        nonisolated(unsafe) var given = false
        nonisolated(unsafe) let input = buffer
        converter.convert(to: out, error: &problem) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : input
        }
        if let problem { throw problem }
        return out.frameLength > 0 ? out : nil
    }
}
