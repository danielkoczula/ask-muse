public enum ExitCode: Int32 {
    case ok = 0, failure = 1, usage = 2, unavailable = 3, unrecognized = 4
    case approval = 5, limit = 6, invalidOutput = 7, timeout = 124, interrupted = 130
}

public struct MuseError: Error, Equatable {
    public let code: ExitCode
    public let message: String
    public var chatID: String?
    public init(_ code: ExitCode, _ message: String, chatID: String? = nil) {
        self.code = code; self.message = message; self.chatID = chatID
    }
}
