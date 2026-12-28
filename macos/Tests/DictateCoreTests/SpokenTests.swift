import AVFoundation
import Testing
@testable import DictateCore

/// Apple's recogniser with a file spoken by the Mac's own `say`. No microphone and no permission. Left out where macOS is older or English is not installed.
@Suite(.serialized) struct SpokenTests {
    static func english() async -> String? {
        guard #available(macOS 26, *) else { return nil }
        let all = await LocalRecogniser().languages()
        return all.first { $0 == "en-GB" } ?? all.first { $0.hasPrefix("en") }
    }

    private func spoken(_ text: String) throws -> [Sound] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("novrin-dictate-\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: url) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-o", url.path, text]
        try say.run()
        say.waitUntilExit()
        let file = try AVAudioFile(forReading: url)
        var out: [Sound] = []
        while file.framePosition < file.length {
            let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 2048)!
            try file.read(into: b)
            out.append(Sound(b))
        }
        return out
    }

    @Test(.enabled { await english() != nil }) func fromSoundToCleanText() async throws {
        let language = try #require(await Self.english())
        let sounds = try spoken("Good morning everyone. [[slnc 1500]] We need new tools full stop. New paragraph. Second, um, Novrin likes the garden.")
        let (stream, feed) = AsyncStream.makeStream(of: Sound.self)
        sounds.forEach { feed.yield($0) }
        feed.finish()
        var last = "", count = 0
        for try await t in LocalRecogniser().hear(stream, language: language, hints: ["Novrin"]) { last = t; count += 1 }
        let clean = Cleaner(language: language, words: ["Novrin"]).clean(last)
        #expect(count > 3)
        #expect(clean.hasPrefix("Good morning") && clean.contains("new tools.\n\nSecond") && clean.contains("garden"), "\(clean)")
    }

    @Test(.enabled { await english() != nil }) func silenceAndNothingAtAll() async throws {
        let language = try #require(await Self.english())
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let quiet = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
        quiet.frameLength = 48000
        for sounds in [[], [Sound(quiet)]] {
            let (stream, feed) = AsyncStream.makeStream(of: Sound.self)
            sounds.forEach { feed.yield($0) }
            feed.finish()
            var last = ""
            for try await t in LocalRecogniser().hear(stream, language: language, hints: []) { last = t }
            #expect(last == "")
        }
    }

    @Test func aLanguageThatIsNotHereIsRefused() async {
        let (stream, feed) = AsyncStream.makeStream(of: Sound.self)
        feed.finish()
        await #expect(throws: LocalRecogniser.Failure.self) { for try await _ in LocalRecogniser().hear(stream, language: "xx-XX", hints: []) {} }
    }
}
