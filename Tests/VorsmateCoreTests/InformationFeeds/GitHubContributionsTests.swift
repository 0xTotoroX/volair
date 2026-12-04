// [INPUT]: GitHub GraphQL 贡献日历的内存响应与错误样例。
// [OUTPUT]: 年度总数、日历星期列及贡献色阶的解析校验。
// [POS]: 不访问网络或本机 GitHub 凭据的系统读取层回归测试。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing

@testable import VorsmateSystem

@Test("GitHub 贡献日历保留星期位置、贡献次数和强度")
func githubContributionCalendarDecoding() throws {
    let response = """
        {"data":{"viewer":{"login":"example","contributionsCollection":{"contributionCalendar":{
          "totalContributions":9,"weeks":[{"contributionDays":[
            {"date":"2026-11-27","weekday":5,"contributionCount":9,"contributionLevel":"FOURTH_QUARTILE"}
          ]}]
        }}}}}
        """
    let value = try GitHubContributionsClient.decode(Data(response.utf8))
    #expect(value.login == "example")
    #expect(value.total == 9 && value.weeks.count == 1)
    #expect(value.weeks[0].first?.weekday == 5)
    #expect(value.weeks[0].first?.contributionLevel == .highest)
    #expect(throws: GitHubContributionsError.self) {
        try GitHubContributionsClient.decode(
            Data(response.replacingOccurrences(of: "\"weekday\":5", with: "\"weekday\":9").utf8))
    }
}
