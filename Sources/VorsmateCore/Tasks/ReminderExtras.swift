// [INPUT]: Optional per-list metadata from the paired connector.
// [OUTPUT]: Stable order, indentation and a display-only fallback when a paired read fails.
// [POS]: Task outline and projection. See VorsmateCore/AGENTS.md.
import Foundation

public struct ReminderExtras: Decodable, Equatable, Sendable {
    public let parents: [String: String]?
    public let order: [String]?
    public let images: [String: [String]]?
    public let version: String?
    public let canAdd, canRemove, canParent, canMove: Bool

    public let isStale: Bool
    public var displayOnly: Self { Self(remembering: self) }

    private init(remembering last: Self) {
        isStale = true
        parents = last.parents
        order = last.order
        images = nil
        version = nil
        canAdd = false
        canRemove = false
        canParent = false
        canMove = false
    }

    private enum CodingKeys: String, CodingKey {
        case parents, order, images, version, canAdd, canRemove, canParent, canMove
    }

    public init(from decoder: Decoder) throws {
        isStale = false
        let values = try decoder.container(keyedBy: CodingKeys.self)
        parents = try? values.decode([String: String].self, forKey: .parents)
        order = try? values.decode([String].self, forKey: .order)
        images = try? values.decode([String: [String]].self, forKey: .images)
        version = try? values.decode(String.self, forKey: .version)
        canAdd = (try? values.decode(Bool.self, forKey: .canAdd)) == true
        canRemove = (try? values.decode(Bool.self, forKey: .canRemove)) == true
        canParent = version != nil && parents != nil && (try? values.decode(Bool.self, forKey: .canParent)) == true
        canMove =
            version != nil && order != nil && parents != nil
            && (try? values.decode(Bool.self, forKey: .canMove)) == true
    }

    public func arranged(_ entries: [ProjectReminderEntry]) -> [ProjectReminderEntry] {
        var sorted = entries
        if let order {
            let ranks = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
            let slots = entries.indices.filter { ranks[entries[$0].id.lowercased()] != nil }
            let mapped = slots.sorted {
                (ranks[entries[$0].id.lowercased()] ?? .max) < (ranks[entries[$1].id.lowercased()] ?? .max)
            }
            for (slot, old) in zip(slots, mapped) { sorted[slot] = entries[old] }
        }
        guard let parents else { return sorted }
        let roots = Set(sorted.filter { parents[$0.id.lowercased()] == "" }.map { $0.id.lowercased() })
        var children: [String: [ProjectReminderEntry]] = [:]
        var top: [ProjectReminderEntry] = []
        for row in sorted {
            if let pid = parents[row.id.lowercased()], roots.contains(pid) {
                children[pid, default: []].append(row)
            } else {
                top.append(row)
            }
        }
        return top.flatMap { [$0] + (children[$0.id.lowercased()] ?? []) }
    }
}
