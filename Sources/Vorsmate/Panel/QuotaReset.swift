// [INPUT]: 服务返回的重置时间或读取时可解释的相对时长。
// [OUTPUT]: 固定宽度的剩余时间、辅助功能提示与精确时刻。到期不推断已补充额度。
// [POS]: 两个额度视图共用的本地时钟，不轮询服务、不修改账户记录。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateSystem

enum QuotaReset {
    static func deadline(_ window: AntigravityQuotaWindowReading?, readAt: Date?) -> Date? {
        if let absolute = window?.resetAt { return absolute }
        guard let readAt, let raw = window?.resetHint?.lowercased() else { return nil }
        // 官网的相对提示必须锚定到读取时刻。日期、时区或语义不明确时只保留原文。
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = ["resets in ", "reset in ", "refreshes in ", "距重置", "距离重置"]
        if let prefix = prefixes.first(where: { text.hasPrefix($0) }) {
            text.removeFirst(prefix.count)
        } else if text.hasSuffix("后重置") {
            text.removeLast("后重置".count)
        } else {
            return nil
        }
        var seconds = 0
        var lastUnit = Int.max
        while !text.isEmpty {
            text = text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { break }
            guard
                let m = text.prefixMatch(
                    of: /^([0-9]{1,4})\s*(days?|d|天|hours?|hrs?|h|小时|minutes?|mins?|m|分钟|分|seconds?|secs?|s|秒)/),
                let count = Int(m.1)
            else { return nil }
            let factor: Int =
                switch m.2.first {
                case "d", "天": 86400
                case "h", "小": 3600
                case "m", "分": 60
                default: 1
                }
            guard factor < lastUnit else { return nil }
            lastUnit = factor
            seconds += count * factor
            text.removeFirst(m.0.count)
        }
        guard lastUnit != Int.max else { return nil }
        return readAt.addingTimeInterval(Double(seconds))
    }

    static func text(until date: Date, at now: Date, approximate: Bool = false) -> String {
        let delta = date.timeIntervalSince(now)
        guard delta.isFinite && delta > 0 else { return "待刷新" }
        let seconds = Int(min(delta.rounded(.up), 86_400 * 1000))
        if seconds >= 86400 * 1000 { return date.formatted(.dateTime.month().day()) }
        if seconds > 86400 {
            let hours = (seconds + 3599) / 3600
            return hours % 24 == 0 ? "\(hours / 24)天" : "\(hours / 24)天\(hours % 24)时"
        }
        if seconds > 3600 || approximate {
            let minutes = (seconds + 59) / 60
            if minutes < 60 { return "\(minutes)分" }
            return minutes % 60 == 0 ? "\(minutes / 60)时" : "\(minutes / 60)时\(minutes % 60)分"
        }
        return String(format: "%02d分%02d秒", seconds / 60, seconds % 60)
    }
}

// 只在读数要变时唤醒。超过一天按小时、最后一小时按秒，估算只精确到分钟。
struct QuotaSchedule: TimelineSchedule {
    let deadline: Date
    let approximate: Bool
    func entries(from startDate: Date, mode: Mode) -> some Sequence<Date> {
        sequence(first: startDate) { instant in
            let remaining = deadline.timeIntervalSince(instant)
            guard remaining.isFinite, remaining > 0 else { return nil }
            let unit: Double = remaining > 86400 ? 3600 : (remaining > 3600 || approximate ? 60 : 1)
            return deadline.addingTimeInterval(-((remaining / unit).rounded(.up) - 1) * unit)
        }
    }
}

struct QuotaResetLabel: View {
    let date: Date
    var approximate = false
    var body: some View {
        TimelineView(QuotaSchedule(deadline: date, approximate: approximate)) { clock in
            let text = QuotaReset.text(until: date, at: clock.date, approximate: approximate)
            let prefix = approximate && date > clock.date ? "约" : ""
            HStack(spacing: 3) {
                Image(systemName: "arrow.clockwise").font(.system(size: 9, weight: .medium))
                Text(prefix + text).monospacedDigit().minimumScaleFactor(0.88)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("额度重置")
            .accessibilityValue(date > clock.date ? prefix + text + "后" : "已到预计时间，待刷新")
            .help(
                (date > clock.date ? prefix + "重置于 " : "已到预计重置时间，请刷新额度 · ")
                    + date.formatted(date: .abbreviated, time: .shortened))
        }
        .frame(height: 13)
    }
}
