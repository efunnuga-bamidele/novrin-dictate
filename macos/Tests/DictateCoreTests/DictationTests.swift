import Foundation
import NovrinKit
import Testing
@testable import DictateCore

@MainActor @Suite struct ListeningTests {
    @Test func holdSpeakLetGo() async {
        let k = await Desk()
        k.d.keyDown()
        #expect(k.d.phase == .listening && k.sound.isOn)
        #expect(await k.until { k.d.heard == "hello" })
        #expect(k.to.typed.isEmpty)
        k.d.keyUp()
        #expect(!k.sound.isOn)          // at once, not some time later
        #expect(k.d.phase == .working)
        #expect(await k.until { k.d.phase == .idle })
        #expect(k.to.text == "Hello world" && k.to.typed.allSatisfy { $0.app == FakeDestination.mail })
        #expect(k.d.last == "Hello world" && k.d.waiting.isEmpty)
    }

    @Test func aRepeatedKeyDownStartsNothingNew() async {
        let k = await Desk()
        k.d.keyDown(); k.d.keyDown()
        #expect(k.sound.starts == 1)
        k.d.keyUp(); k.d.keyDown()
        #expect(k.sound.starts == 1 && !k.sound.isOn)
    }

    @Test func escapeDropsEverything() async {
        let k = await Desk()
        k.d.keyDown()
        #expect(await k.until { k.d.heard == "hello" })
        k.d.cancel()
        #expect(k.d.phase == .idle && !k.sound.isOn)
        k.d.keyUp()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(k.to.typed.isEmpty && k.d.waiting.isEmpty && k.d.last == nil && k.d.phase == .idle)
    }

    @Test func escapeWhileTheTextIsBeingMade() async {
        let k = await Desk()
        k.recogniser.hangs = true
        k.d.keyDown()
        #expect(await k.until { k.d.heard == "hello" })
        k.d.keyUp(); k.d.cancel()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(k.d.phase == .idle && k.to.typed.isEmpty && k.d.last == nil)
    }

    @Test func escapeWhileTypingStopsTheRest() async {
        let k = await Desk()
        k.recogniser.final = String(repeating: "word ", count: 40)
        k.to.afterSend = { k.d.cancel() }
        #expect(await k.dictate())
        try? await Task.sleep(for: .milliseconds(30))
        #expect(k.to.typed.count == 1)
    }

    @Test func aShortTapIsNotADictation() async {
        let k = await Desk { $0.shortest = .seconds(5) }
        k.d.keyDown(); k.d.keyUp()
        #expect(k.d.phase == .idle && !k.sound.isOn)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(k.to.typed.isEmpty)
    }

    @Test func aLostKeyUpIsNoticed() async {
        let k = await Desk()
        final class Key { var down = true }
        let key = Key()
        k.d.keyIsDown = { key.down }
        k.d.keyDown()
        #expect(await k.until { k.d.heard == "hello" })
        try? await Task.sleep(for: .milliseconds(30))
        #expect(k.d.phase == .listening)
        key.down = false
        #expect(await k.until { !k.sound.isOn })
        #expect(await k.until { k.to.text == "Hello world" })
    }

    @Test func aKeyboardThatNeverSaysDownIsNotBelieved() async {
        let k = await Desk()
        k.d.keyIsDown = { false }
        k.d.keyDown()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(k.d.phase == .listening)
        k.d.cancel()
    }

    @Test func withoutAnyDownItStopsSoon() async {
        let k = await Desk { $0.unsure = .milliseconds(60) }
        var lost = 0
        k.d.keyIsDown = { false }
        k.d.keyWasLost = { lost += 1 }
        k.d.keyDown()
        #expect(await k.until { k.kept?.reason == .notSure })
        #expect(!k.sound.isOn && k.to.typed.isEmpty && lost == 1)
    }

    @Test func aKeyUpLostRightAtTheStart() async {
        let k = await Desk()
        var asked = 0
        k.d.keyIsDown = { asked += 1; return asked == 1 }
        k.d.keyDown()
        #expect(await k.until { !k.sound.isOn })
    }

    @Test func aBumpedKeyLosesNothing() async {
        let k = await Desk { $0.shortcut = .zero }
        k.d.keyDown()
        #expect(await k.until { k.d.heard == "hello" })
        k.d.otherKey()
        #expect(!k.sound.isOn)
        #expect(await k.until { k.kept?.reason == .otherKey })
        #expect(k.kept?.text == "Hello world" && k.to.typed.isEmpty)
    }

    @Test func aSlipBeforeAnythingIsHeard() async {
        let k = await Desk { $0.shortcut = .zero }
        k.recogniser.partial = ""
        k.d.keyDown()
        #expect(await k.until { k.to.asked > 0 })
        k.d.otherKey()
        #expect(await k.until { k.kept?.reason == .otherKey })
        #expect(k.kept?.text == "Hello world" && !k.sound.isOn)
    }

    @Test func theKeyAgainBeforeTheTextIsDone() async {
        let k = await Desk()
        k.to.slow = .milliseconds(30)
        k.d.keyDown()
        #expect(await k.until { k.d.heard == "hello" })
        k.d.keyUp()
        k.d.keyDown()
        #expect(k.d.phase == .working && k.sound.starts == 1)
        #expect(await k.until { k.d.phase == .listening })
        #expect(k.to.text == "Hello world" && k.sound.isOn && k.sound.starts == 2)
        k.d.cancel()
        // Let go again before the text was done: nothing starts
        k.d.keyDown()
        #expect(await k.until { k.d.heard == "hello" })
        k.d.keyUp(); k.d.keyDown(); k.d.keyUp()
        #expect(await k.until { !k.d.isBusy })
        try? await Task.sleep(for: .milliseconds(30))
        #expect(k.d.phase == .idle && !k.sound.isOn && k.sound.starts == 3)
    }

    @Test func afterSleepTheKeyStartsAfresh() async {
        let k = await Desk()
        var lost = 0
        k.d.keyWasLost = { lost += 1 }
        k.d.keyDown(); k.d.interrupt()
        #expect(lost == 1 && !k.sound.isOn)
    }

    @Test func aShortcutAtTheStartIsDropped() async {
        let k = await Desk()
        k.d.keyDown()
        #expect(await k.until { k.d.heard == "hello" })
        k.d.otherKey()
        #expect(k.d.phase == .idle && !k.sound.isOn && k.d.waiting.isEmpty)
    }

    @Test func sleepWhileTheTextIsBeingMade() async {
        let k = await Desk()
        k.d.keyDown()
        #expect(await k.until { k.d.heard == "hello" })
        k.d.keyUp(); k.d.interrupt()
        #expect(await k.until { k.kept?.reason == .interrupted })
        #expect(k.to.typed.isEmpty)
    }

    @Test func beforeTheLanguagesAreKnown() {
        let d = Dictation(store: DictateStore(folder: AppFolder(url: FileManager.default.temporaryDirectory.appendingPathComponent("novrin-dictate-none-\(UUID().uuidString)"))), sound: FakeSound(), recogniser: FakeRecogniser(), destination: FakeDestination(), permissions: FakePermissions())
        d.keyDown()
        if case .telling(.trouble) = d.phase {} else { Issue.record("\(d.phase)") }
    }

    @Test func onlyALineBreak() async {
        let k = await Desk()
        k.recogniser.final = "new line"
        #expect(await k.dictate())
        #expect(k.to.text == "\n" && k.d.phase == .idle)
    }

    @Test func itNeverListensForever() async {
        let k = await Desk { $0.longest = .milliseconds(60) }
        k.d.keyDown()
        #expect(await k.until { !k.sound.isOn })
        #expect(await k.until { k.kept != nil })
        #expect(k.kept?.reason == .tooLong && k.kept?.text == "Hello world" && k.to.typed.isEmpty)
    }

    @Test func sleepAndLockStopItWithoutTyping() async {
        let k = await Desk()
        k.d.keyDown()
        #expect(await k.until { k.d.heard == "hello" })
        k.d.interrupt()
        #expect(!k.sound.isOn)
        #expect(await k.until { k.kept?.reason == .interrupted })
        #expect(k.to.typed.isEmpty)
        k.d.interrupt()     // nothing to stop
        #expect(k.kept != nil)
    }

    @Test func theMicrophoneIsPulledOut() async {
        let k = await Desk()
        k.d.keyDown()
        #expect(await k.until { k.d.heard == "hello" })
        k.sound.ended?()
        #expect(await k.until { k.kept?.reason == .interrupted })
        #expect(!k.sound.isOn)
    }

    @Test func aMissingPermissionIsSaidAndNothingIsHeard() async {
        let cases: [((Desk) -> Void, Message)] = [
            ({ $0.permissions.microphone = .refused }, Message.needsMicrophone), ({ $0.permissions.microphone = .notAsked }, .needsMicrophone),
            ({ $0.permissions.speech = .notAsked }, .needsSpeech), ({ $0.permissions.accessibility = false }, .needsAccessibility),
            ({ $0.to.secureTyping = true }, .password), ({ $0.store.update { $0.language = "fr-FR" } }, .noLanguage),
        ]
        for (change, message) in cases {
            let k = await Desk()
            change(k)
            k.d.keyDown()
            #expect(k.d.phase == .telling(message))
            #expect(k.sound.starts == 0 && k.recogniser.used.isEmpty)
        }
    }

    @Test func noLanguageAtAll() async {
        let k = await Desk()
        k.recogniser.installed = []
        await k.d.refreshLanguages()
        k.d.keyDown()
        #expect(k.d.phase == .telling(.noLanguage) && k.sound.starts == 0)
    }

    @Test func aMicrophoneThatDoesNotStart() async {
        let k = await Desk()
        k.sound.refuses = Trouble(errorDescription: "No microphone")
        k.d.keyDown()
        #expect(k.d.phase == .telling(.trouble("No microphone")))
    }

    @Test func nothingWasSaid() async {
        let k = await Desk()
        k.recogniser.partial = "um"; k.recogniser.final = "um."
        #expect(await k.dictate())
        #expect(k.d.phase == .telling(.nothingHeard) && k.to.typed.isEmpty && k.d.waiting.isEmpty)
    }

    @Test func theRecogniserFails() async {
        let k = await Desk()
        k.recogniser.fails = "It broke."
        #expect(await k.dictate())
        #expect(k.kept?.text == "Hello" && k.kept?.reason == .trouble("It broke.") && k.to.typed.isEmpty)
        k.recogniser.partial = ""
        k.d.keyDown(); k.d.keyUp()
        #expect(await k.until { k.d.phase == .telling(.trouble("It broke.")) })
    }

    @Test func theRecogniserGivesUpWhileTheKeyIsDown() async {
        let k = await Desk()
        k.recogniser.givesUp = true
        k.d.keyDown()
        #expect(await k.until { k.kept != nil })
        #expect(!k.sound.isOn && k.to.typed.isEmpty)
    }

    @Test func theRecogniserNeverComesBack() async {
        let k = await Desk { $0.finish = .milliseconds(40) }
        k.recogniser.hangs = true
        #expect(await k.dictate())
        #expect(k.kept?.reason == .tooSlow && k.kept?.text == "Hello")
    }

    @Test func languageAndHints() async {
        let k = await Desk()
        k.recogniser.installed = ["de-DE", "en-GB"]
        await k.d.refreshLanguages()
        k.store.update { $0.language = "de-DE"; $0.words = ["Novrin"]; $0.replacements = [Replacement(from: "mfg", to: "Mit freundlichen Grüßen")] }
        #expect(await k.dictate())
        #expect(k.recogniser.used.first?.language == "de-DE" && k.recogniser.used.first?.hints == ["Novrin", "Mit freundlichen Grüßen"])
    }

    @Test func choosingALanguage() {
        #expect(Dictation.pick(nil, from: ["de-DE", "en-GB", "en-US"], preferred: ["en-US"]) == "en-US")
        #expect(Dictation.pick(nil, from: ["de-DE", "en-GB"], preferred: ["fr-FR", "en-AU"]) == "en-GB")
        #expect(Dictation.pick(nil, from: ["de-DE"], preferred: ["fr-FR"]) == "de-DE")
        #expect(Dictation.pick("fr-FR", from: ["de-DE"], preferred: ["de-DE"]) == nil)
    }
}

@MainActor @Suite struct PlaceTests {
    @Test func anotherAppCameToTheFront() async {
        let k = await Desk()
        #expect(await k.dictate { k.to.front = FakeDestination.notes })
        #expect(k.to.typed.isEmpty)
        #expect(k.kept?.reason == .otherApp("Mail") && k.d.waiting.map(\.text) == ["Hello world"] && k.d.last == "Hello world")
    }

    @Test func anotherWindowOfTheSameApp() async {
        let k = await Desk()
        #expect(await k.dictate { k.to.window = WindowToken("window 2" as NSString) })
        #expect(k.to.typed.isEmpty && k.kept?.reason == .otherWindow("Mail"))
    }

    @Test func theWindowIsGone() async {
        let k = await Desk()
        #expect(await k.dictate { k.to.window = nil })
        #expect(k.to.typed.isEmpty && k.kept?.reason == .otherWindow("Mail"))
    }

    @Test func theKeyboardIsInAPanelOfAnotherApp() async {
        let k = await Desk()
        k.to.isElsewhere = true
        #expect(await k.dictate())
        #expect(k.to.typed.isEmpty && k.kept?.reason == .elsewhere("Mail"))
    }

    @Test func anAppThatDoesNotAnswer() async {
        let atTheStart = await Desk()
        atTheStart.to.answered = false
        #expect(await atTheStart.dictate { atTheStart.to.answered = true })
        #expect(atTheStart.to.typed.isEmpty && atTheStart.kept?.reason == .noAnswer("Mail"))
        let atTheEnd = await Desk()
        #expect(await atTheEnd.dictate { atTheEnd.to.answered = false })
        #expect(atTheEnd.to.typed.isEmpty && atTheEnd.kept?.reason == .noAnswer("Mail"))
    }

    @Test func oneMissedAnswerWhileTypingIsForgiven() async {
        let k = await Desk()
        k.recogniser.final = String(repeating: "word ", count: 20)
        k.to.afterSend = { if k.to.typed.count == 2 { let n = k.to.asked; k.to.answered = false; k.to.beforePlace = { if k.to.asked > n + 1 { k.to.answered = true } } } }
        #expect(await k.dictate())
        #expect(k.kept == nil && k.to.typed.count == 5)
    }

    @Test func aSlowAppIsNotCutOff() async {
        let k = await Desk { $0.finish = .milliseconds(100) }
        k.recogniser.final = String(repeating: "word ", count: 40)
        k.to.slow = .milliseconds(25)
        #expect(await k.dictate())
        #expect(k.kept == nil && k.to.typed.count == 10)
    }

    @Test func anAppThatNeverSaysItsWindow() async {
        let k = await Desk()
        k.to.window = nil
        #expect(await k.dictate())
        #expect(k.to.text == "Hello world")
    }

    @Test func theAppChangesWhileTheWindowIsLookedAt() async {
        let k = await Desk()
        #expect(await k.dictate { k.to.beforePlace = { k.to.front = FakeDestination.notes } })
        #expect(k.to.typed.isEmpty && k.kept?.reason == .otherApp("Mail"))
    }

    @Test func theAppChangesInTheMiddleOfTyping() async {
        let k = await Desk()
        k.recogniser.final = String(repeating: "word ", count: 40)
        k.to.afterSend = { if k.to.typed.count == 3 { k.to.front = FakeDestination.notes } }
        #expect(await k.dictate())
        #expect(k.to.typed.count == 3 && k.to.typed.allSatisfy { $0.app == FakeDestination.mail })
        #expect(k.kept?.partly == true && k.kept?.text.count == 199)
    }

    @Test func aPasswordFieldFromTheStart() async {
        let k = await Desk()
        k.to.isPassword = true
        k.d.keyDown()
        #expect(await k.until { k.d.phase == .telling(.password) })
        #expect(!k.sound.isOn)
        k.d.keyUp()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(k.to.typed.isEmpty)
    }

    @Test func aPanelThatIsGoneAtTheEnd() async {
        let k = await Desk()
        k.to.isElsewhere = true
        #expect(await k.dictate { k.to.isElsewhere = false })
        #expect(k.to.typed.isEmpty && k.kept?.reason == .elsewhere("Mail"))
    }

    @Test func aPasswordFieldThatAnswersLate() async {
        for interrupted in [false, true] {
            let k = await Desk()
            k.store.update { $0.keepsHistory = true }
            k.to.isPassword = true
            k.to.slow = .milliseconds(80)
            k.d.keyDown()
            #expect(await k.until { k.d.heard == "hello" })
            if interrupted { k.d.interrupt() } else { k.d.keyUp() }
            #expect(k.d.phase == .working)
            #expect(await k.until { !k.d.isBusy })
            #expect(k.d.phase == .telling(.password) && k.to.typed.isEmpty)
            #expect(k.d.waiting.isEmpty && k.d.last == nil && k.store.history.isEmpty)
        }
    }

    @Test func aPasswordFieldAtTheEnd() async {
        for change in [{ $0.isPassword = true }, { $0.secureTyping = true }] as [(FakeDestination) -> Void] {
            let k = await Desk()
            #expect(await k.dictate { change(k.to) })
            #expect(k.to.typed.isEmpty && k.kept?.reason == .password)
        }
    }

    @Test func aPasswordFieldInTheMiddle() async {
        for change in [{ $0.isPassword = true }, { $0.secureTyping = true }] as [(FakeDestination) -> Void] {
            let k = await Desk()
            k.recogniser.final = String(repeating: "word ", count: 40)
            k.to.afterSend = { change(k.to) }
            #expect(await k.dictate())
            #expect(k.to.typed.count == 1 && k.kept?.reason == .password && k.kept?.partly == true)
        }
    }

    @Test func accessibilityTakenAwayMeanwhile() async {
        let k = await Desk()
        #expect(await k.dictate { k.permissions.accessibility = false })
        #expect(k.to.typed.isEmpty && k.kept?.reason == .noAccessibility)
    }

    @Test func oneLineFields() async {
        let k = await Desk()
        k.recogniser.final = "hello new line world"
        k.to.takesLines = false
        #expect(await k.dictate())
        #expect(k.to.text == "Hello World")
    }

    @Test func keptTextsWaitAndGo() async throws {
        let k = await Desk()
        #expect(await k.dictate { k.to.front = FakeDestination.notes })
        k.to.front = FakeDestination.mail
        k.recogniser.final = "second"
        #expect(await k.dictate { k.to.front = FakeDestination.notes })
        #expect(k.d.waiting.map(\.text) == ["Second", "Hello world"])
        k.d.dismiss()
        #expect(k.d.phase == .idle && k.d.waiting.count == 2)
        k.d.remove(try #require(k.d.waiting.first).id)
        #expect(k.d.waiting.map(\.text) == ["Hello world"])
        k.d.forgetAll()
        #expect(k.d.waiting.isEmpty && k.d.last == nil)
    }
}

@MainActor @Suite struct StoreTests {
    private func files(_ k: Desk) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: k.folder.path)) ?? [] }

    @Test func noTextIsWrittenUnlessAsked() async {
        let k = await Desk()
        #expect(await k.dictate())
        #expect(await k.dictate { k.to.front = FakeDestination.notes })
        #expect(k.store.history.isEmpty && files(k) == ["settings.json"])
        #expect((try? String(contentsOf: k.folder.appendingPathComponent("settings.json"), encoding: .utf8))?.lowercased().contains("hello") == false)
    }

    @Test func theHistoryAndItsEnd() async {
        let k = await Desk()
        k.store.update { $0.keepsHistory = true }
        #expect(await k.dictate())
        #expect(k.store.history.map(\.text) == ["Hello world"])
        #expect(DictateStore(folder: AppFolder(url: k.folder)).history.map(\.text) == ["Hello world"])
        k.store.update { $0.keepsHistory = false }
        k.recogniser.final = "second"
        #expect(await k.dictate())
        #expect(k.store.history.count == 1)
        k.store.forgetAll()
        #expect(k.store.history.isEmpty && files(k) == ["settings.json"])
        k.store.forgetAll()
        #expect(k.store.problem == nil)
    }

    @Test func onlyTheLastHundred() async {
        let k = await Desk()
        k.store.update { $0.keepsHistory = true }
        for n in 0..<105 { k.store.remember("\(n)") }
        #expect(k.store.history.count == 100 && k.store.history.first?.text == "104")
        k.store.forget(k.store.history[0].id)
        #expect(k.store.history.first?.text == "103")
    }

    @Test func settingsComeBackAndDamageIsSaid() async throws {
        let k = await Desk()
        k.store.update { $0.key = .combo(KeyCombo(keyCode: 49, option: true, control: true)); $0.words = ["Novrin"] }
        #expect(DictateStore(folder: AppFolder(url: k.folder)).settings == k.store.settings)
        try Data("{".utf8).write(to: k.folder.appendingPathComponent("settings.json"))
        try Data("[{".utf8).write(to: k.folder.appendingPathComponent("history.json"))
        let again = DictateStore(folder: AppFolder(url: k.folder))
        #expect(again.settings == DictateSettings() && again.problem != nil)
        #expect(!files(k).contains { $0.hasPrefix("history") })
    }
}
