// [INPUT]: 最近成功的读取时间、本次请求状态和系统动态效果偏好。
// [OUTPUT]: 额度条与双环共用的单行状态。时刻只表示成功读取，不表示重置时间或请求发起时间。
// [POS]: 原生面板的额度反馈，不发起查询、不推断额度值。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI

enum QuotaReadout: Equatable {
    case unread
    case loading(Date?)
    case failed(Date?)
    case recorded(Date)
    case current(Date)

    init(readAt: Date?, pending: Bool, failed: Bool, recorded: Bool = false) {
        if pending {
            self = .loading(readAt)
        } else if failed {
            self = .failed(readAt)
        } else if let readAt {
            self = recorded ? .recorded(readAt) : .current(readAt)
        } else {
            self = .unread
        }
    }

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }

    var hasCurrentReading: Bool {
        if case .current = self { return true }
        return false
    }

    var spokenTitle: String {
        if case .loading(.some) = self { return "正在刷新，" + title() }
        return title()
    }

    func title(now: Date = .now, calendar: Calendar = .current) -> String {
        // 旧记录跨天时不能只写时分。跨年保留年份，避免把去年的结果当成今天。
        func stamp(_ date: Date) -> String {
            let time = String(
                format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
            if calendar.isDate(date, inSameDayAs: now) { return time }
            let day = "\(calendar.component(.month, from: date))/\(calendar.component(.day, from: date))"
            if calendar.isDate(date, equalTo: now, toGranularity: .year) { return "\(day) \(time)" }
            return "\(calendar.component(.year, from: date))/\(day)"
        }
        switch self {
        case .unread: return "未读取"
        case .loading(nil): return "读取中"
        case .loading(let date?), .recorded(let date): return "上次 " + stamp(date)
        case .failed(nil): return "暂不可用"
        case .failed(let date?): return "更新失败 · 上次 " + stamp(date)
        case .current(let date): return "读取于 " + stamp(date)
        }
    }
}

struct QuotaReadoutLabel: View {
    let state: QuotaReadout
    let reduceMotion: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text(state.title())
                .monospacedDigit()
                .lineLimit(1)
                .contentTransition(reduceMotion ? .identity : .opacity)
                .animation(reduceMotion ? nil : PanelMotion.disclosureText, value: state)
            if state.isLoading {
                if reduceMotion {
                    Image(systemName: "hourglass")
                } else {
                    ProgressView().controlSize(.mini)
                }
            }
        }
        .font(.callout)
        .foregroundStyle(state.isFailure ? Color.primary : .secondary)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.spokenTitle)
    }
}
