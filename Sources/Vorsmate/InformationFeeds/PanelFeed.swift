// [INPUT]: 可见视图的结构化任务、每个来源的读取函数与刷新间隔。
// [OUTPUT]: 去重后的单项最近读数、可选的有限样本、失败原因、手动重试与按单调时钟限频的刷新。
// [POS]: 各信息页模块独立保留读数，隔离预览使用比特币样例；视图消失时 SwiftUI 取消任务。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Combine
import Foundation
import VorsmateSystem

@MainActor
final class PanelFeed<Value: Sendable & Equatable>: ObservableObject {
    @Published private(set) var value: Value?
    @Published private(set) var failed = false
    private(set) var failureDescription: String?
    private let interval: Duration
    private var nextUpdate: ContinuousClock.Instant?
    private var revision = 0

    private let historyLimit: Int
    private(set) var history: [Value] = []

    init(interval: Duration, historyLimit: Int = 0) {
        self.historyLimit = historyLimit
        self.interval = interval
    }

    func clear() {
        requestRefresh()
        history.removeAll()
        if value != nil { value = nil }
        failureDescription = nil
    }

    func requestRefresh() {
        revision += 1
        nextUpdate = nil
        if failed { failed = false }
    }

    func watch(_ fetch: @Sendable () async throws -> Value) async {
        let current = revision
        let clock = ContinuousClock()
        while !Task.isCancelled && revision == current {
            if let nextUpdate {
                do { try await clock.sleep(until: nextUpdate) } catch { return }
            }
            guard !Task.isCancelled, revision == current else { return }
            do {
                let fresh = try await fetch()
                guard !Task.isCancelled, revision == current else { return }
                let hadFailure = failureDescription != nil
                failureDescription = nil
                if historyLimit > 0, fresh != value {
                    history.append(fresh)
                    if history.count > historyLimit { history.removeFirst() }
                }
                if fresh != value || hadFailure { value = fresh }
                if failed { failed = false }
            } catch {
                guard !Task.isCancelled, revision == current else { return }
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                if !failed || message != failureDescription {
                    failureDescription = message
                    failed = true
                }
            }
            nextUpdate = clock.now.advanced(by: failed ? min(interval, .seconds(60)) : interval)
        }
    }
}

extension WeatherMarketClient {
    static let preview = Self { request in
        let json: String
        switch request.url?.host {
        case "api.open-meteo.com":
            json =
                #"{"current":{"temperature_2m":19,"weather_code":2,"is_day":1,"time":1795752000},"daily":{"temperature_2m_min":[12],"temperature_2m_max":[21]}}"#
        case "geocoding-api.open-meteo.com":
            json = #"{"results":[{"name":"示例市","latitude":0,"longitude":0}]}"#
        case "api.nasdaq.com":
            json =
                #"{"data":{"primaryData":{"lastSalePrice":"20,000.00","percentageChange":"+0.42%","lastTradeTimestamp":"Nov 25, 2026"}}}"#
        case "api.coingecko.com":
            json = #"{"bitcoin":{"usd":95870.42,"usd_24h_change":-1.4,"last_updated_at":1795752000}}"#
        case "open.er-api.com":
            json = #"{"result":"success","base_code":"USD","rates":{"CNY":7.0012},"time_last_update_unix":1795737600}"#
        default: throw URLError(.unsupportedURL)
        }
        return Data(json.utf8)
    }
}
