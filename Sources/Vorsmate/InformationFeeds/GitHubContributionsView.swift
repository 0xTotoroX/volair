// [INPUT]: GitHub 贡献日历、信息页可见状态和共用展开绑定。
// [OUTPUT]: 近 14 周缩览、使用共用挥手图标的年度贡献摘要、等高加载占位、可悬停定位的热力图及原位重试。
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
    @State private var hovered: GitHubContributionCalendar.Day?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var loading: Bool { feed.value == nil && !feed.failed }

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
                status: summary, value: nil, readoutLineLimit: 1,
                loadingWidth: loading ? 122 : nil, summaryIdentifier: "githubContributions.summary",
                accessibilityValue: "\(summary)，\(expanded ? "已展开" : "已收起")",
                open: { expanded.toggle() }
            ) {
                if feed.failed {
                    Button("重试") {
                        feed.requestRefresh()
                        refresh += 1
                    }
                    .accessibilityIdentifier("githubContributions.retry")
                }
            }
            .overlay(alignment: .trailing) {
                if !expanded, !stale, let calendar = feed.value {
                    ContributionCells(calendar: calendar, hovered: nil, compact: true)
                        .frame(width: 63)
                        .padding(.trailing, horizontalPadding)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
                if expanded, !feed.failed, let hovered {
                    Text("\(hovered.date) · \(hovered.contributionCount.formatted()) 次")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: 183, alignment: .trailing)
                        .padding(.trailing, horizontalPadding)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("githubContributions.day")
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : PanelMotion.feedback, value: hovered != nil)
            if expanded {
                PanelInlineCard {
                    VStack(alignment: .leading, spacing: 6) {
                        if let calendar = feed.value {
                            if stale { Text("上次数据").font(.callout).foregroundStyle(.secondary) }
                            ContributionGrid(calendar: calendar, hovered: $hovered)
                        } else if loading {
                            PanelLoadingShape { ContributionCells(calendar: nil, hovered: nil) }
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("正在同步 GitHub 贡献")
                        } else {
                            Text(summary).font(.callout).foregroundStyle(.secondary)
                                .frame(minHeight: 42)
                        }
                    }
                    .panelDisclosureFirstRow(.githubContributions)
                    .animation(reduceMotion ? nil : PanelMotion.disclosureText, value: loading)
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.bottom, 12)
            }
        }
        .onChange(of: expanded) { _, open in if !open { hovered = nil } }
        .task(id: visible ? refresh : nil) {
            guard visible else { return }
            await feed.watch(read)
        }
    }
}

private struct ContributionGrid: View {
    let calendar: GitHubContributionCalendar
    @Binding var hovered: GitHubContributionCalendar.Day?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false

    var body: some View {
        GeometryReader { geometry in
            let step = min(6, geometry.size.width / CGFloat(calendar.weeks.count))
            ContributionCells(
                calendar: calendar, hovered: hovered, reveal: revealed || reduceMotion || hovered != nil ? 1 : 0
            )
            .onAppear {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.52)) { revealed = true }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let week = Int(point.x / max(1, step))
                    let day = Int(point.y / max(1, step))
                    let next =
                        calendar.weeks.indices.contains(week)
                        ? calendar.weeks[week].first { $0.weekday == day } : nil
                    if next != hovered { hovered = next }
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
        .onDisappear { hovered = nil }
    }

}

private struct ContributionCells: View, Animatable {
    let calendar: GitHubContributionCalendar?
    let hovered: GitHubContributionCalendar.Day?
    var compact = false
    nonisolated var reveal = 1.0
    nonisolated var animatableData: Double {
        get { reveal }
        set { reveal = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let count = compact ? 14 : calendar?.weeks.count ?? 53
            let step = min(6, size.width / CGFloat(max(1, count)))
            func cell(_ column: Int, _ row: Int) -> Path {
                let rect = CGRect(
                    x: CGFloat(column) * step, y: CGFloat(row) * step,
                    width: max(0, step - 1), height: max(0, step - 1))
                return Path(roundedRect: rect, cornerRadius: 1)
            }
            if let calendar {
                for (week, days) in calendar.weeks.suffix(count).enumerated() {
                    let front = reveal * Double(count + 9) - Double(week)
                    context.opacity = 0.18 + 0.82 * min(1, max(0, front / 9))
                    for day in days {
                        let path = cell(week, day.weekday)
                        context.fill(path, with: .color(color(for: day.contributionLevel)))
                        if day == hovered { context.stroke(path, with: .color(.primary), lineWidth: 1) }
                    }
                }
            } else {
                for column in 0..<count {
                    for row in 0..<7 { context.fill(cell(column, row), with: .foreground) }
                }
            }
        }
        .frame(height: compact ? 31.5 : 42)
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
