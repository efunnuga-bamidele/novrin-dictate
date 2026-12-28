import AVFoundation

/// A moment of sound on its way from the microphone to the recogniser.
public struct Sound: @unchecked Sendable {
    // Written once by whoever makes it, only read afterwards
    public let buffer: AVAudioPCMBuffer
    public init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
}

/// Where sound comes from. In the app the microphone, in tests something invented.
@MainActor public protocol SoundSource: AnyObject {
    /// `ended` is called when the sound stops by itself, for example because the microphone was pulled out.
    func start(level: @escaping @Sendable (Float) -> Void, ended: @escaping @MainActor @Sendable () -> Void) throws -> AsyncStream<Sound>
    /// Must have stopped listening when it returns. Also ends the stream.
    func stop()
}

/// Turns sound into text, on this Mac.
public protocol Recogniser: Sendable {
    /// The languages that are installed, such as “en-GB”.
    func languages() async -> [String]
    /// Everything understood so far, again and again; the last one is final. Ends after the sound does.
    func hear(_ sound: AsyncStream<Sound>, language: String, hints: [String]) -> AsyncThrowingStream<String, Error>
}

public struct AppRef: Equatable, Sendable {
    public let pid: pid_t
    public let name: String
    public let bundle: String?
    public init(pid: pid_t, name: String, bundle: String? = nil) {
        self.pid = pid
        self.name = name
        self.bundle = bundle
    }
}

/// Tells one window from another without knowing anything about it.
public struct WindowToken: Equatable, @unchecked Sendable {
    private let object: AnyObject
    public init(_ object: AnyObject) { self.object = object }
    public static func == (a: Self, b: Self) -> Bool { CFEqual(a.object, b.object) }
}

/// Where the cursor is.
public struct Place: Equatable, Sendable {
    public var app: AppRef
    /// Nil when the app does not say.
    public var window: WindowToken?
    public var isPassword: Bool
    /// False for fields with one line, and for terminals, where a line break would run a command.
    public var takesLines: Bool
    /// Keys go to another app than the one in front: a search panel, for example.
    public var isElsewhere: Bool
    /// False when the app did not answer in time. The rest then says nothing.
    public var answered: Bool
    public init(app: AppRef, window: WindowToken? = nil, isPassword: Bool = false, takesLines: Bool = true, isElsewhere: Bool = false, answered: Bool = true) {
        self.app = app
        self.window = window
        self.isPassword = isPassword
        self.takesLines = takesLines
        self.isElsewhere = isElsewhere
        self.answered = answered
    }
}

/// The app the text goes to.
@MainActor public protocol Destination: AnyObject {
    /// The app in front, now.
    var front: AppRef? { get }
    /// macOS protects the keyboard because a password is being typed.
    var secureTyping: Bool { get }
    func place(in app: AppRef) async -> Place
    /// Sends one piece to this app and to no other.
    func send(_ piece: Typing.Piece, to app: AppRef)
}

public enum Permission: Equatable, Sendable { case notAsked, given, refused }

@MainActor public protocol Permissions: AnyObject {
    var microphone: Permission { get }
    var accessibility: Bool { get }
    /// Always given where macOS does not ask for it.
    var speech: Permission { get }
}
