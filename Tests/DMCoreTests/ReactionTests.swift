import DMCore
import Foundation
import Testing

@MainActor
struct ReactionTests {
    private func database() throws -> (MessageDatabase, URL) {
        let url = FileManager.default.temporaryDirectory.appending(path: "gramline-reactions-\(UUID().uuidString)/messages.sqlite")
        return (try MessageDatabase(url: url), url)
    }
    private func message(_ id: String = "post", reactions: [MessageReaction]? = nil, kind: String = "text") -> Message {
        var message = Message(id: id, threadID: "thread", senderID: "me", text: "Shared a reel", timestamp: 100, isOwn: true, kind: kind)
        message.reactions = reactions
        return message
    }
    private var laugh: MessageReaction { MessageReaction(senderID: "9007199254740993", emoji: "😂", timestamp: 200, logMessageID: "log") }

    @Test func historyRemovesOnlyConfirmedReactionPlaceholders() throws {
        let (db, url) = try database(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try db.upsert([message("log", kind: "attachment"), message("another-log", kind: "attachment"), message("real-attachment", kind: "attachment")])
        try db.upsert([message(reactions: [laugh]), message("another-log", kind: "reaction_log")])
        let messages = try db.messages(in: "thread")
        #expect(Set(messages.map(\.id)) == ["post", "real-attachment"])
        #expect(messages.first { $0.id == "post" }?.reactions == [laugh])
        // A late, content-less echo of a known action log must stay hidden too.
        #expect(try db.upsert([message("log", kind: "attachment")]).isEmpty)
        #expect(try db.messages(in: "thread").count == 2)
        let reopened = try MessageDatabase(url: url)
        #expect(try reopened.messages(in: "thread").first { $0.id == "post" }?.reactions == [laugh])
    }

    @Test func liveReactionsReplacePerSenderWithoutCreatingUnreadMessages() throws {
        let (db, url) = try database(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try db.upsert([message()])
        let conversation = try db.conversations().first
        try db.applyReaction(ReactionUpdate(threadID: "thread", messageID: "post", reaction: laugh))
        try db.applyReaction(ReactionUpdate(threadID: "thread", messageID: "post", reaction: laugh))
        let heart = MessageReaction(senderID: laugh.senderID, emoji: "❤️", timestamp: 300, logMessageID: "heart-log")
        try db.applyReaction(ReactionUpdate(threadID: "thread", messageID: "post", reaction: heart))
        let another = MessageReaction(senderID: "someone-else", emoji: "❤️")
        try db.applyReaction(ReactionUpdate(threadID: "thread", messageID: "post", reaction: another))
        #expect(try db.messages(in: "thread").count == 1)
        #expect(try db.messages(in: "thread").first?.reactions == [heart, another])
        #expect(try db.conversations().first == conversation)
        #expect(try db.unreadMessageCount() == 0)
        try db.applyReaction(ReactionUpdate(threadID: "thread", messageID: "post", reaction: laugh, removed: true))
        try db.applyReaction(ReactionUpdate(threadID: "thread", messageID: "post", reaction: laugh))
        #expect(try db.messages(in: "thread").first?.reactions == [heart, another])
        try db.applyReaction(ReactionUpdate(threadID: "thread", messageID: "post", reaction: heart, removed: true))
        #expect(try db.messages(in: "thread").first?.reactions == [another])
    }

    @Test func logOnlyRemovalFindsTheOriginalMessageAcrossRestart() throws {
        let (db, url) = try database(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try db.upsert([message(reactions: [laugh])])
        let reopened = try MessageDatabase(url: url)
        let removal = ReactionUpdate(threadID: "thread", messageID: "log", reaction: MessageReaction(senderID: "", emoji: "", logMessageID: "log"), removed: true)
        #expect(try reopened.applyReaction(removal))
        #expect(try reopened.messages(in: "thread").first?.reactions == [])
        #expect(try reopened.applyReaction(removal))
        #expect(try reopened.messages(in: "thread").count == 1)
        #expect(try !reopened.applyReaction(ReactionUpdate(threadID: "other-thread", messageID: "log", reaction: removal.reaction, removed: true)))
    }

    @Test func reactionBeforeItsMessagePersistsAndConversationDeletionClearsIt() throws {
        let (db, url) = try database(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try db.applyReaction(ReactionUpdate(threadID: "thread", messageID: "post", reaction: laugh))
        #expect(try db.messages(in: "thread").isEmpty)
        let reopened = try MessageDatabase(url: url)
        try reopened.upsert([message()])
        #expect(try reopened.messages(in: "thread").first?.reactions == [laugh])
        try reopened.deleteConversation(id: "thread")
        try reopened.upsert([message()])
        #expect(try reopened.messages(in: "thread").first?.reactions == [])
    }

    @Test func staleHistoryCannotOverwriteLiveAdditionsOrRemovals() throws {
        let (db, url) = try database(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let beforeAddition = db.reactionRevision
        try db.applyReaction(ReactionUpdate(threadID: "thread", messageID: "post", reaction: laugh))
        try db.upsert([message(reactions: [])], reactionSnapshotRevision: beforeAddition)
        #expect(try db.messages(in: "thread").first?.reactions == [laugh])
        let beforeRemoval = db.reactionRevision
        try db.applyReaction(ReactionUpdate(threadID: "thread", messageID: "post", reaction: laugh, removed: true))
        try db.upsert([message(reactions: [laugh])], reactionSnapshotRevision: beforeRemoval)
        #expect(try db.messages(in: "thread").first?.reactions == [])
        // A history request started after the live update is authoritative.
        try db.upsert([message(reactions: [laugh])], reactionSnapshotRevision: db.reactionRevision)
        #expect(try db.messages(in: "thread").first?.reactions == [laugh])
        try db.upsert([message()]) // Send acknowledgement or message echo, no reaction snapshot.
        #expect(try db.messages(in: "thread").first?.reactions == [laugh])
        try db.upsert([message(reactions: [])])
        #expect(try db.messages(in: "thread").first?.reactions == [])
    }

    @Test func wireDecodingPreservesEmojiAndStringIdentifiers() throws {
        let raw = #"{"threadID":"thread","messageID":"post","removed":false,"reaction":{"senderID":"9007199254740993","emoji":"👨‍👩‍👧‍👦","timestamp":123,"logMessageID":"log"}}"#
        let update = try JSONDecoder().decode(ReactionUpdate.self, from: Data(raw.utf8))
        #expect(update.reaction.senderID == "9007199254740993")
        #expect(update.reaction.emoji == "👨‍👩‍👧‍👦")
        #expect(update.reaction.logMessageID == "log")
    }
}
