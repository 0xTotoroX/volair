// [INPUT]: GitHub 贡献日历、信息页可见状态和刷新回调。
// [OUTPUT]: 一行年度贡献数、全年热力图、日期悬停和读取失败后的重试。
// [POS]: 信息页模块；复用总览行及单列分组，不持有登录凭据。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore
import VorsmateSystem

struct GitHubContributionsView: View {
    @ObservedObject var feed: PanelFeed<GitHubContributionCalendar>
    let visible: Bool
    let read: @Sendable () async throws -> GitHubContributionCalendar
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding
    @State private var refresh = 0

    private var stale: Bool { feed.failed || feed.failureDescription != nil }

    private var summary: String {
        if let calendar = feed.value {
            return "近一年 \(calendar.total.formatted()) 次贡献" + (stale ? " · 上次数据" : "")
        }
        return feed.failed ? feed.failureDescription ?? "GitHub 贡献暂不可用" : "正在同步"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelActionSummaryRow(
                title: PluginID.githubContributions.title, symbol: PluginID.githubContributions.symbol,
                status: summary, statusColor: stale || feed.value == nil ? .secondary : .primary,
                value: nil, prominentReadout: true, iconImage: PanelModuleIcon.github
            ) {
                if feed.failed {
                    Button("重试") {
                        feed.requestRefresh()
                        refresh += 1
                    }
                    .accessibilityIdentifier("githubContributions.retry")
                }
            }
            .accessibilityIdentifier("githubContributions.summary")
            if let calendar = feed.value {
                ContributionGrid(calendar: calendar)
                    .padding(.leading, horizontalPadding + PanelRowContent.titleInset)
                    .padding(.trailing, horizontalPadding)
                    .padding(.bottom, 12)
            }
        }
        .task(id: visible ? refresh : nil) {
            guard visible else { return }
            await feed.watch(read)
        }
    }
}

private struct ContributionGrid: View {
    let calendar: GitHubContributionCalendar
    @State private var hovered: GitHubContributionCalendar.Day?

    var body: some View {
        GeometryReader { geometry in
            let step = min(6, geometry.size.width / CGFloat(calendar.weeks.count))
            Canvas { context, _ in
                for (week, days) in calendar.weeks.enumerated() {
                    for day in days {
                        let cell = CGRect(
                            x: CGFloat(week) * step, y: CGFloat(day.weekday) * step,
                            width: max(0, step - 1), height: max(0, step - 1))
                        context.fill(
                            Path(roundedRect: cell, cornerRadius: 1), with: .color(color(for: day.contributionLevel)))
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let week = Int(point.x / max(1, step))
                    let day = Int(point.y / max(1, step))
                    hovered =
                        calendar.weeks.indices.contains(week)
                        ? calendar.weeks[week].first { $0.weekday == day } : nil
                case .ended:
                    hovered = nil
                }
            }
        }
        .frame(height: 42)
        .help(
            hovered.map { "\($0.date) · \($0.contributionCount.formatted()) 次贡献" }
                ?? "\(calendar.login) · 近一年 GitHub 贡献"
        )
        .accessibilityRepresentation {
            Text("\(calendar.login) 的 GitHub 贡献热力图，近一年 \(calendar.total.formatted()) 次贡献")
        }
        .accessibilityIdentifier("githubContributions.calendar")
    }

    private func color(for level: GitHubContributionCalendar.Day.Level) -> Color {
        switch level {
        case .empty: .primary.opacity(0.08)
        case .low: .green.opacity(0.27)
        case .medium: .green.opacity(0.48)
        case .high: .green.opacity(0.70)
        case .highest: .green
        }
    }
}
