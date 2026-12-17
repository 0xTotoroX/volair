// [INPUT]: 外部程序写入的本地 UTF-8 JSON 快照。
// [OUTPUT]: 约束字段和条数的 v1 只读信息，校验错误只包含协议字段。
// [POS]: 信息页自定义信息的通用数据契约，不依赖图形界面或脚本。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation

package struct WidgetSource: Codable, Equatable, Identifiable, Sendable {
    package let id: UUID
    package let path: String
    package var enabled: Bool
    package init(path: String) {
        self.id = UUID()
        self.path = path
        self.enabled = true
    }
}

package struct WidgetProblem: Error, Equatable, Sendable {
    package let message: String
    package init(_ message: String) { self.message = message }
}

package struct WidgetSnapshot: Equatable, Sendable {
    package enum Tone: String, Sendable { case ok, warning, error, neutral }
    package struct Day: Equatable, Sendable {
        package let date: String
        package let tone: Tone
        package let text: String
    }
    package enum Item: Equatable, Sendable {
        case row(String, String, Tone)
        case text(String)
        case progress(String, Double, Double, String)
        case calendar(String, [Day])
    }
    package static let byteLimit = 65_536
    package let title: String
    package let icon: String?
    package let updatedAt: Date
    package let expiresAt: Date?
    package let summary: String
    package let tone: Tone
    package let items: [Item]

    package func isExpired(at now: Date) -> Bool {
        expiresAt.map { now >= $0 } ?? false
    }

    package init(data: Data, now: Date = Date()) throws {
        guard data.count <= Self.byteLimit else { throw WidgetProblem("文件超过 64 KB") }
        guard String(data: data, encoding: .utf8) != nil, !data.contains(0),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw WidgetProblem("请检查 JSON 格式与 UTF-8 编码") }
        let root = Fields(values: json, prefix: "")
        guard try root.number("version") == 1 else { throw WidgetProblem("仅支持 version 1") }
        title = try root.string("title", 40)
        icon = try root.optionalString("icon", 32)
        updatedAt = try root.instant("updatedAt")
        guard updatedAt.timeIntervalSince(now) <= 300 else { throw WidgetProblem("updatedAt 晚于当前时间") }
        expiresAt = try json["expiresAt"].map { _ in try root.instant("expiresAt") }
        if let expiresAt, expiresAt <= updatedAt { throw WidgetProblem("expiresAt 必须晚于 updatedAt") }
        let header = try root.object("summary")
        summary = try header.string("text", 80)
        tone = try header.tone()
        let list = try root.objects("items", limit: 8)
        items = try list.map { try $0.item() }
    }

    private struct Fields {
        let values: [String: Any]
        let prefix: String

        func invalid(_ key: String) -> WidgetProblem { WidgetProblem("\(prefix)\(key) 格式有误") }
        func string(_ key: String, _ limit: Int) throws -> String {
            guard let value = values[key] as? String, value.unicodeScalars.count <= limit,
                !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
            else { throw invalid(key) }
            return value
        }
        func optionalString(_ key: String, _ limit: Int) throws -> String? {
            try values[key].map { _ in try string(key, limit) }
        }
        func object(_ key: String) throws -> Fields {
            guard let value = values[key] as? [String: Any] else { throw invalid(key) }
            return Fields(values: value, prefix: prefix + key + ".")
        }
        func objects(_ key: String, limit: Int) throws -> [Fields] {
            guard let list = values[key] as? [[String: Any]], list.count <= limit else { throw invalid(key) }
            return list.enumerated().map { Fields(values: $1, prefix: "\(prefix)\(key)[\($0)].") }
        }
        func number(_ key: String) throws -> Double {
            guard let value = values[key] as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                value.doubleValue.isFinite
            else { throw invalid(key) }
            return value.doubleValue
        }
        func tone() throws -> Tone {
            guard let value = values["tone"] as? String, let tone = Tone(rawValue: value) else {
                throw invalid("tone")
            }
            return tone
        }
        func instant(_ key: String) throws -> Date {
            let value = try string(key, 64)
            guard
                value.wholeMatch(
                    of:
                        /[0-9]{4}-[0-9]{2}-[0-9]{2}T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](\.[0-9]+)?(Z|[+-]([01][0-9]|2[0-3]):[0-5][0-9])/
                ) != nil,
                Self.date(String(value.prefix(10))) != nil,
                let result = try? Date.ISO8601FormatStyle(includingFractionalSeconds: value.contains(".")).parse(value)
            else { throw invalid(key) }
            return result
        }
        static func date(_ day: String) -> Date? {
            let format = Date.ISO8601FormatStyle().year().month().day()
            guard let date = try? format.parse(day), format.format(date) == day else { return nil }
            return date
        }
        func item() throws -> Item {
            switch try string("type", 16) {
            case "row":
                return try .row(string("label", 40), string("value", 80), values["tone"] == nil ? .neutral : tone())
            case "text": return try .text(string("text", 160))
            case "progress":
                let value = try number("value")
                let max = try number("max")
                guard max > 0, value >= 0, value <= max else { throw invalid("value / max") }
                return try .progress(string("label", 40), value, max, optionalString("unit", 8) ?? "")
            case "calendar":
                let days = try objects("days", limit: 7)
                guard days.count == 7 else { throw invalid("days") }
                var previous: Date?
                let parsed = try days.map { field in
                    let day = try field.string("date", 10)
                    guard let date = Self.date(day), previous == nil || date == previous?.addingTimeInterval(86400)
                    else { throw field.invalid("date") }
                    previous = date
                    return try Day(date: day, tone: field.tone(), text: field.string("text", 40))
                }
                return try .calendar(string("label", 40), parsed)
            default: throw invalid("type")
            }
        }
    }
}
