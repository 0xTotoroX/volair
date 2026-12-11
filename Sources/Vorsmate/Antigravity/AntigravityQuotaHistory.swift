// [INPUT]: Volair 已核验邮箱和来源的完整四项额度。
// [OUTPUT]: 当前设备上逐账号的最近成功读数，只包含邮箱、百分比、来源类别和读取时间。
// [POS]: Antigravity 面板的本机历史读数，独立于官网位置、登录和云同步。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import VorsmateCore
import VorsmateSystem

struct AntigravityQuotaHistory {
    enum Origin: String, Codable { case cli, web }

    private struct Entry: Codable {
        let email: String
        let origin: Origin
        let date: Date
        let groups: [AntigravityQuotaGroupReading]

        var isComplete: Bool {
            let expectedGroups = AntigravityWebQuotaParser.requiredGroupNames
            let expectedWindows = AntigravityWebQuotaParser.requiredWindowNames
            return groups.count == expectedGroups.count && Set(groups.map(\.name)) == Set(expectedGroups)
                && groups.allSatisfy { group in
                    group.windows.count == expectedWindows.count
                        && Set(group.windows.map(\.name)) == Set(expectedWindows)
                        && group.windows.allSatisfy { (0...1).contains($0.remainingFraction) }
                }
        }
    }

    let defaults: UserDefaults

    private func key(_ email: String) -> String { "antigravity.quota-history.v1." + email }

    func restore(_ account: AntigravityAccount) -> AntigravityWebAccountRowState {
        var row = AntigravityWebAccountRowState(account: account)
        guard let data = defaults.data(forKey: key(account.email)),
            let entry = try? JSONDecoder().decode(Entry.self, from: data),
            entry.email == account.email, entry.isComplete, entry.date <= Date()
        else { return row }
        row.groups = entry.groups
        row.readAt = entry.date
        row.readingSource = entry.origin
        return row
    }

    func save(_ reading: AntigravityAccountQuotaReading) {
        // 官网的相对倒计时只在采集时有效，重开面板仅恢复当时的百分比。
        let groups = reading.groups.map { group in
            AntigravityQuotaGroupReading(
                name: group.name,
                windows: group.windows.map {
                    AntigravityQuotaWindowReading(name: $0.name, remainingFraction: $0.remainingFraction)
                })
        }
        let entry = Entry(
            email: reading.normalizedEmail, origin: reading.source == .cli ? .cli : .web,
            date: reading.readAt, groups: groups)
        guard reading.freshness == .live, entry.isComplete, let data = try? JSONEncoder().encode(entry)
        else { return }
        defaults.set(data, forKey: key(entry.email))
    }

    func remove(_ email: String) { defaults.removeObject(forKey: key(email)) }
}
