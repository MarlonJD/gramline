import Foundation

public struct MessageReaction: Codable, Sendable, Equatable {
    public var senderID: String
    public var emoji: String
    public var timestamp: Int64
    public var logMessageID: String

    public init(senderID: String, emoji: String, timestamp: Int64 = 0, logMessageID: String = "") {
        self.senderID = senderID; self.emoji = emoji; self.timestamp = timestamp; self.logMessageID = logMessageID
    }
}

public struct ReactionUpdate: Codable, Sendable {
    public var threadID: String
    public var messageID: String
    public var reaction: MessageReaction
    public var removed: Bool

    public init(threadID: String, messageID: String, reaction: MessageReaction, removed: Bool = false) {
        self.threadID = threadID; self.messageID = messageID; self.reaction = reaction; self.removed = removed
    }
}
