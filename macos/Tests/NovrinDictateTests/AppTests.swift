import AppKit
import DictateCore
import NovrinKit
import Testing
@testable import NovrinDictate

@MainActor @Suite struct HoldKeyTests {
    private let option = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.option.rawValue | 0x40)
    private func key(_ log: @escaping (String) -> Void) -> HoldKey {
        let k = HoldKey()
        k.isDeaf = true
        k.onDown = { log("down") }; k.onUp = { log("up") }; k.onOther = { log("other") }; k.onEscape = { log("escape") }
        return k
    }

    @Test func aSingleKeyWaitsAMoment() async {
        var log: [String] = []
        let k = key { log.append($0) }
        #expect(k.set(.rightOption))
        k.flags(option); k.flags([])
        #expect(log.isEmpty)
        k.flags(option)
        let end = ContinuousClock.now + .seconds(3)
        while log.isEmpty, .now < end { try? await Task.sleep(for: .milliseconds(5)) }
        k.flags([])
        #expect(log == ["down", "up"])
    }
    @Test func changingTheKeyForgetsTheOldOne() async {
        var log: [String] = []
        let k = key { log.append($0) }
        _ = k.set(.rightOption)
        k.flags(option)
        _ = k.set(.rightCommand)
        try? await Task.sleep(for: .milliseconds(300))
        k.flags(option)
        #expect(log.isEmpty)
    }
    @Test func aShortcutGoesDownOnceAndUpOnce() {
        var log: [String] = []
        let k = key { log.append($0) }
        _ = k.set(.combo(KeyCombo(keyCode: 49, option: true, control: true)))
        k.pressed(1, down: true); k.pressed(1, down: true); k.pressed(1, down: false); k.pressed(1, down: false); k.pressed(2, down: true)
        #expect(log == ["down", "up", "escape"])
    }
    @Test func notWhileAShortcutIsRecorded() {
        var log: [String] = []
        let k = key { log.append($0) }
        HotKeys.shared.suspended = true
        defer { HotKeys.shared.suspended = false }
        _ = k.set(.combo(KeyCombo(keyCode: 49, option: true)))
        k.pressed(1, down: true); k.pressed(1, down: false)
        #expect(log.isEmpty)
    }
}

@Suite struct MessageTests {
    @Test func onlyAKeptTextStays() async {
        #expect(Message.needsMicrophone.stays != nil && Message.needsMicrophone.need == .microphone && Message.needsAccessibility.need == .accessibility)
        #expect(Need.allCases.allSatisfy { $0.page.scheme == "x-apple.systempreferences" })
    }
}
