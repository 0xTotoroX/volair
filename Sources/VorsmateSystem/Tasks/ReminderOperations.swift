// [INPUT]: Explicit image and layout actions on a known list and Apple reminder.
// [OUTPUT]: Scoped connector messages. No file names, credentials or shared state.
// [POS]: Separate from the EventKit tree. See VorsmateSystem/AGENTS.md.
import Foundation
import VorsmateCore

public struct ReminderOperation: Encodable, Sendable {
    public let action: String
    public var listIds: [String]?
    public var listId: String?
    public var id: String?
    public var expectedVersion: String?
    public var parentId: String?
    public var anchorId: String?
    public var after: Bool?
    public var imageId: String?
    public var data: Data?
    public var expectedImages: [String]?

    public init(_ action: String, item: ReminderItem? = nil) {
        self.action = action
        listId = item?.listID
        id = item?.id
    }
}

public struct ReminderOperationResult: Decodable, Sendable {
    public let lists: [String: ReminderExtras]?
    public let list: ReminderExtras?
    public let verified: Bool?
    public let imageId: String?
    public let mime: String?
    public let data: Data?
}
