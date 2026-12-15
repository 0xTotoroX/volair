// [INPUT]: 本机 GitHub CLI 的 github.com 登录及 GraphQL 贡献日历。
// [OUTPUT]: 近一年各周的日期、次数和贡献等级，以及可操作的读取错误。
// [POS]: 信息页的数据读取层；凭据由 GitHub CLI 管理，预览使用内存样例。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation

public struct GitHubContributionCalendar: Equatable, Sendable {
    public struct Day: Decodable, Equatable, Sendable {
        public enum Level: String, Codable, CaseIterable, Sendable {
            case empty = "NONE"
            case low = "FIRST_QUARTILE"
            case medium = "SECOND_QUARTILE"
            case high = "THIRD_QUARTILE"
            case highest = "FOURTH_QUARTILE"
        }

        public let date: String
        public let weekday: Int
        public let contributionCount: Int
        public let contributionLevel: Level
    }

    public let login: String
    public let total: Int
    public let weeks: [[Day]]
}

public enum GitHubContributionsError: LocalizedError {
    case missingCLI, signedOut, unavailable

    public var errorDescription: String? {
        switch self {
        case .missingCLI: "未安装 GitHub CLI"
        case .signedOut: "请先登录 GitHub CLI"
        case .unavailable: "GitHub 贡献暂不可用"
        }
    }
}

public enum GitHubContributionsClient {
    private struct Response: Decodable {
        struct Viewer: Decodable {
            struct Collection: Decodable {
                struct Calendar: Decodable {
                    struct Week: Decodable {
                        let contributionDays: [GitHubContributionCalendar.Day]
                    }
                    let totalContributions: Int
                    let weeks: [Week]
                }
                let contributionCalendar: Calendar
            }
            let login: String
            let contributionsCollection: Collection
        }
        struct Payload: Decodable {
            let viewer: Viewer
        }
        let data: Payload
    }

    private static let query = """
        query {
          viewer {
            login
            contributionsCollection {
              contributionCalendar {
                totalContributions
                weeks {
                  contributionDays { date weekday contributionCount contributionLevel }
                }
              }
            }
          }
        }
        """

    public static func read() async throws -> GitHubContributionCalendar {
        guard
            let executable = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].first(
                where: FileManager.default
                    .isExecutableFile(atPath:))
        else { throw GitHubContributionsError.missingCLI }

        var environment = ProcessInfo.processInfo.environment
        for name in ["GH_TOKEN", "GITHUB_TOKEN", "GH_ENTERPRISE_TOKEN", "GITHUB_ENTERPRISE_TOKEN"] {
            environment.removeValue(forKey: name)
        }
        environment["GH_PROMPT_DISABLED"] = "1"
        environment["GH_NO_UPDATE_NOTIFIER"] = "1"
        let result = try await LocalToolProcess.run(
            URL(fileURLWithPath: executable), ["api", "graphql", "--hostname", "github.com", "-f", "query=\(query)"],
            environment: environment, timeout: 12)
        if result.status == 4 || (result.status != 0 && result.output.contains("gh auth login")) {
            throw GitHubContributionsError.signedOut
        }
        guard result.status == 0 else { throw GitHubContributionsError.unavailable }
        return try decode(Data(result.output.utf8))
    }

    static func decode(_ data: Data) throws -> GitHubContributionCalendar {
        guard let viewer = try? JSONDecoder().decode(Response.self, from: data).data.viewer else {
            throw GitHubContributionsError.unavailable
        }
        let calendar = viewer.contributionsCollection.contributionCalendar
        let weeks = calendar.weeks.map(\.contributionDays)
        guard !viewer.login.isEmpty, calendar.totalContributions >= 0, (1...54).contains(weeks.count),
            weeks.allSatisfy({
                $0.count <= 7 && $0.allSatisfy { (0...6).contains($0.weekday) && $0.contributionCount >= 0 }
            })
        else { throw GitHubContributionsError.unavailable }
        return GitHubContributionCalendar(login: viewer.login, total: calendar.totalContributions, weeks: weeks)
    }

    public static func preview() -> GitHubContributionCalendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = calendar.date(from: DateComponents(year: 2025, month: 11, day: 30))!
        let dateFormat = Date.ISO8601FormatStyle(timeZone: calendar.timeZone)
            .year().month().day().dateSeparator(.dash)
        let weeks = (0..<53).map { week in
            (0..<7).map { weekday in
                let offset = week * 7 + weekday
                let date = start.addingTimeInterval(Double(offset) * 86_400).formatted(dateFormat)
                let index = weekday == 0 || (week * 13 + weekday * 7) % 9 < 3 ? 0 : (week + weekday * 11) % 5
                return GitHubContributionCalendar.Day(
                    date: date, weekday: weekday, contributionCount: index * 3, contributionLevel: .allCases[index])
            }
        }
        let total = weeks.flatMap { $0 }.reduce(0) { $0 + $1.contributionCount }
        return GitHubContributionCalendar(login: "example", total: total, weeks: weeks)
    }
}
