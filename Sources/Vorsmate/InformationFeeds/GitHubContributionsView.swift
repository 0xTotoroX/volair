// [INPUT]: GitHub 贡献日历、信息页可见状态和共用展开绑定。
// [OUTPUT]: 年度贡献摘要、按需展开的热力图及原位重试。
// [POS]: 信息页模块；复用总览行及单列分组，不持有登录凭据。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore
import VorsmateSystem

struct GitHubContributionsView: View {
    @ObservedObject var feed: PanelFeed<GitHubContributionCalendar>
    let visible: Bool
    @Binding var expanded: Bool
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
                status: summary, value: nil, readoutLineLimit: 1, iconImage: PanelModuleIcon.github,
                summaryIdentifier: "githubContributions.summary",
                accessibilityValue: "\(summary)，\(expanded ? "已展开" : "已收起")",
                open: feed.value == nil ? nil : { expanded.toggle() }
            ) {
                if feed.failed {
                    Button("重试") {
                        feed.requestRefresh()
                        refresh += 1
                    }
                    .accessibilityIdentifier("githubContributions.retry")
                }
            }
            if expanded, let calendar = feed.value {
                PanelInlineCard {
                    VStack(alignment: .leading, spacing: 6) {
                        if stale {
                            Text("上次数据").font(.callout).foregroundStyle(.secondary)
                                .panelDisclosureFirstRow(.githubContributions)
                        }
                        ContributionGrid(calendar: calendar)
                            .panelDisclosureFirstRow(.githubContributions, when: !stale)
                    }
                }
                .padding(.horizontal, horizontalPadding)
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
