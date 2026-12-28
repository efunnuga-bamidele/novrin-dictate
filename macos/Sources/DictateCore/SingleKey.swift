import AppKit

/// Right ⌥ or Right ⌘ held alone. With anything else it is a normal shortcut, and Dictate keeps out of it.
public struct SingleKey: Sendable {
    public enum Change: Equatable, Sendable { case down, up, other }
    private let mine: UInt, twin: UInt, own: NSEvent.ModifierFlags
    public private(set) var isDown = false

    public init(rightCommand: Bool) {
        // Left and right are told apart only by these bits, from IOKit's IOLLEvent.h
        (mine, twin, own) = rightCommand ? (0x10, 0x08, .command) : (0x40, 0x20, .option)
    }

    /// `flags` are the modifier keys that are down now.
    public mutating func changed(_ flags: NSEvent.ModifierFlags) -> Change? {
        let here = flags.rawValue & mine != 0
        let others = !flags.intersection([.command, .option, .control, .shift, .function]).subtracting(own).isEmpty || flags.rawValue & twin != 0
        // Coming from ⌥⇧ down to ⌥ alone is the end of a shortcut and not a start
        let wasFree = self.wasFree
        self.wasFree = flags.intersection([.command, .option, .control, .shift, .function]).isEmpty
        if isDown {
            if !here { isDown = false; return .up }
            if others { isDown = false; return .other }
            return nil
        }
        guard here, !others, wasFree else { return nil }
        isDown = true
        return .down
    }
    private var wasFree = true

    /// Its going up was missed.
    public mutating func release() { isDown = false; wasFree = true }
}
