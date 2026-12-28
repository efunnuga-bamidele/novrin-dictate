import NovrinUI

extension Emblem {
    /// A microphone.
    static let dictate = Emblem(light: 0xB8FFF2, middle: 0x1F9C90, dark: 0x0A4650, body: drop, marks: [
        .init("M120 74a20 20 0 0 1 20 20v34a20 20 0 0 1-40 0V94a20 20 0 0 1 20-20Z"),
        .init("M82 124a38 38 0 0 0 76 0M120 162v20", stroke: 11, opacity: 0.8),
    ])
    static let words = Emblem(light: 0xFFE0A6, middle: 0xD9742A, dark: 0x6B260C, body: square, marks: [
        .init("M74 160l32-84h12l32 84M86 132h52", stroke: 13), .init("M166 118v42", stroke: 11, opacity: 0.7),
    ])
    static let texts = Emblem(light: 0xB9E4FF, middle: 0x2A7FDC, dark: 0x12306E, body: folded, marks: [.init("M74 100h62M74 128h88M74 156h70", stroke: 12)])
}
