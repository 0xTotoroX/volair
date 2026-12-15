// [INPUT]: 用户选择的城市、可见面板的天气及行情读数。
// [OUTPUT]: 可用遥控器展开的温标和天气图、换城与取消、简短行情摘要、涨跌和采样趋势、等高占位及更新失败提示。
// [POS]: 复用总览模块样式，天气及行情独立启停。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Combine
import SwiftUI
import VorsmateCore
import VorsmateSystem

struct WeatherSection: View {
    @ObservedObject var feed: PanelFeed<WeatherReading>
    let city: WeatherCity?
    let client: WeatherMarketClient
    let visible: Bool
    @Binding var expanded: Bool
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding
    let selectCity: (WeatherCity) -> Void
    let protectInteraction: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var changingCity = false
    private var loading: Bool { city != nil && feed.value == nil && !feed.failed }

    private var summary: String {
        guard city != nil else { return "未设城市" }
        guard let reading = feed.value else { return feed.failed ? "暂不可用" : "正在获取" }
        return degrees(reading.temperature) + "C · " + (feed.failed ? "上次数据" : reading.condition)
    }

    private var todayRange: String? {
        guard let low = feed.value?.low, let high = feed.value?.high, low <= high else { return nil }
        return "今日 \(degrees(low)) – \(degrees(high))"
    }

    private func degrees(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0))) + "°"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                expanded.toggle()
            } label: {
                PanelSummaryRow(
                    title: "天气", symbol: PluginID.weather.symbol, status: summary, loadingWidth: loading ? 88 : nil,
                    accessoryWidth: 126
                )
                .overlay(alignment: .trailing) {
                    if !expanded, !feed.failed, city != nil, let reading = feed.value,
                        let range = TemperatureRange(reading)
                    {
                        range
                            .padding(.trailing, horizontalPadding)
                            .accessibilityHidden(true)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }
                }
            }
            .buttonStyle(PanelTitleButtonStyle())
            .accessibilityIdentifier("weather.summary")
            .panelTarget("weather.summary") { expanded.toggle() }
            .accessibilityLabel("天气")
            .accessibilityValue(
                [city?.name, summary, feed.failed ? nil : todayRange, expanded ? "已展开" : "已收起"].compactMap { $0 }
                    .joined(separator: "，"))
            if expanded {
                PanelInlineCard {
                    VStack(alignment: .leading, spacing: 10) {
                        if let city, !changingCity {
                            HStack {
                                Text(city.name)
                                    .fontWeight(.medium)
                                    .lineLimit(1)
                                    .help(city.name)
                                Spacer(minLength: 8)
                                PanelChoiceMenu(title: "天气来源", current: "来源") {
                                    if let reading = feed.value {
                                        Text(
                                            "观测 \(reading.observedAt.formatted(.dateTime.month().day().hour().minute()))"
                                        )
                                    }
                                    Link("Open-Meteo", destination: URL(string: "https://open-meteo.com/")!)
                                }
                                .accessibilityIdentifier("weather.source")
                                Button("换城") { changingCity = true }
                                    .buttonStyle(PanelCommandButtonStyle())
                                    .accessibilityIdentifier("weather.changeCity")
                            }
                            .panelDisclosureFirstRow(.weather)
                            Group {
                                if loading {
                                    PanelLoadingShape { RoundedRectangle(cornerRadius: 10).frame(height: 86) }
                                        .accessibilityLabel("正在获取天气")
                                } else if let reading = feed.value {
                                    WeatherLandscape(
                                        reading: reading, temperature: degrees(reading.temperature),
                                        range: todayRange, stale: feed.failed, visible: visible)
                                } else {
                                    Text(summary).foregroundStyle(.secondary)
                                }
                            }
                            .frame(minHeight: 86, alignment: .leading)
                            .animation(reduceMotion ? nil : PanelMotion.disclosureText, value: loading)
                        } else {
                            WeatherCityPicker(
                                client: client, protectInteraction: protectInteraction,
                                cancel: city == nil ? nil : { changingCity = false }
                            ) { location in
                                selectCity(location)
                                changingCity = false
                            }
                        }
                    }
                    .font(.system(size: 13))
                    .animation(reduceMotion ? nil : PanelMotion.disclosure, value: changingCity)
                }
                .padding(.horizontal, horizontalPadding).padding(.bottom, 12)
            }
        }
        .onChange(of: expanded) { _, open in if !open { changingCity = false } }
        .task(id: visible ? city : nil) {
            guard visible, let city else { return }
            await feed.watch { try await client.weather(in: city) }
        }
    }
}

private struct WeatherCityPicker: View {
    let client: WeatherMarketClient
    let protectInteraction: (Bool) -> Void
    let cancel: (() -> Void)?
    let select: (WeatherCity) -> Void
    @State private var query = ""
    @State private var options: [WeatherCity] = []
    @State private var message = ""
    @State private var searching = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("搜索城市", text: $query).textFieldStyle(.roundedBorder).focused($focused)
                    .accessibilityIdentifier("weather.search")
                if let cancel {
                    Button("取消", action: cancel)
                        .buttonStyle(PanelCommandButtonStyle())
                        .accessibilityIdentifier("weather.cancel")
                }
            }
            .panelDisclosureFirstRow(.weather)
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
            if searching { PanelLoadingLine(width: 128, label: "正在搜索城市") }
            ForEach(options, id: \.self) { location in
                Button {
                    select(location)
                } label: {
                    HStack {
                        Text(location.name)
                        Spacer()
                        Text([location.admin1, location.country].compactMap { $0 }.joined(separator: " · "))
                            .lineLimit(1).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .frame(minHeight: cancel == nil ? nil : 120, alignment: .topLeading)
        .onChange(of: focused) { _, active in protectInteraction(active) }
        .onDisappear { if focused { protectInteraction(false) } }
        .task(id: query) {
            options = []
            message = ""
            searching = false
            let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.count >= 2 else { return }
            do {
                try await Task.sleep(for: .milliseconds(350))
                try Task.checkCancellation()
                searching = true
                let found = try await client.cities(matching: name)
                try Task.checkCancellation()
                searching = false
                options = found
                if found.isEmpty { message = "未找到城市" }
            } catch {
                guard !Task.isCancelled else { return }
                searching = false
                message = "暂时无法搜索城市"
            }
        }
    }
}

struct MarketsSection: View {
    let feeds: [MarketInstrument: PanelFeed<MarketQuote>]
    let client: WeatherMarketClient
    let visible: Bool
    @Binding var expanded: Bool
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding
    @State private var failedInstruments: Set<MarketInstrument> = []

    private var status: String {
        if failedInstruments.isEmpty { return "纳指100 · BTC · 美元兑人民币" }
        return failedInstruments.count == feeds.count ? "报价更新失败" : "部分报价更新失败"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelActionSummaryRow(
                title: PluginID.markets.title, symbol: PluginID.markets.symbol, status: status,
                statusColor: failedInstruments.isEmpty ? .secondary : .red, value: nil, readoutLineLimit: 1,
                summaryIdentifier: "markets.summary", accessibilityLabel: PluginID.markets.title,
                accessibilityValue: [status, expanded ? "已展开" : "已收起"]
                    .filter { !$0.isEmpty }.joined(separator: "，"),
                open: { expanded.toggle() }
            ) {
                if expanded {
                    PanelChoiceMenu(title: "行情来源", current: "来源") {
                        ForEach(MarketInstrument.allCases, id: \.self) { instrument in
                            if let feed = feeds[instrument] {
                                MarketQuoteSource(instrument: instrument, feed: feed)
                            }
                        }
                    }
                    .accessibilityIdentifier("markets.source")
                }
            }
            if expanded {
                let firstInstrument = MarketInstrument.allCases.first { feeds[$0] != nil }
                PanelInlineCard {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(MarketInstrument.allCases, id: \.self) { instrument in
                            if let feed = feeds[instrument] {
                                MarketPriceRow(instrument: instrument, feed: feed)
                                    .panelDisclosureFirstRow(.markets, when: instrument == firstInstrument)
                                    .task(id: visible) {
                                        guard visible else { return }
                                        await feed.watch { try await client.quote(instrument) }
                                    }
                            }
                        }
                    }
                }
                .padding(.horizontal, horizontalPadding).padding(.bottom, 12)
            }
        }
        .onReceive(Publishers.MergeMany(feeds.map { instrument, feed in feed.$failed.map { (instrument, $0) } })) {
            instrument, failed in
            if failed != failedInstruments.contains(instrument) {
                if failed { failedInstruments.insert(instrument) } else { failedInstruments.remove(instrument) }
            }
        }
    }
}

private struct MarketPriceRow: View {
    let instrument: MarketInstrument
    @ObservedObject var feed: PanelFeed<MarketQuote>
    @Environment(\.colorScheme) private var scheme

    private func changeColor(_ change: Double) -> Color {
        guard change != 0 else { return .secondary }
        if scheme == .dark { return change > 0 ? .mint : Color(red: 1, green: 0.48, blue: 0.44) }
        return change > 0 ? Color(red: 0, green: 0.42, blue: 0.29) : Color(red: 0.72, green: 0.17, blue: 0.18)
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            Text(instrument.title).font(.system(size: 13, weight: .medium))
            Spacer(minLength: 0)
            if let quote = feed.value {
                if !feed.failed, let trend = MarketTrend(samples: feed.history.map(\.value)) {
                    trend.frame(width: 52, height: 22)
                        .help("最近 \(feed.history.count) 次不同报价，按读取顺序排列")
                        .accessibilityHidden(true)
                }
                VStack(alignment: .trailing, spacing: 1) {
                    Text(quote.value.formatted(.number.precision(.fractionLength(instrument == .dollarYuan ? 4 : 2))))
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .contentTransition(reduceMotion ? .identity : .numericText(value: quote.value))
                        .animation(reduceMotion ? nil : PanelMotion.disclosure, value: quote.value)
                    if feed.failed {
                        Text("上次数据").foregroundStyle(.secondary)
                    } else if let change = quote.changePercent {
                        Text(instrument.changeText(change))
                            .foregroundStyle(changeColor(change))
                    }
                }
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .frame(minWidth: 100, alignment: .trailing)
            } else if feed.failed {
                Text("暂不可用").foregroundStyle(.secondary)
            } else {
                PanelLoadingLine(width: instrument == .nasdaq100 ? 90 : 72, label: "正在获取报价")
            }
        }
        .frame(minHeight: 36)
        .animation(reduceMotion ? nil : PanelMotion.disclosureText, value: feed.value == nil)
    }
}

struct MarketTrend: View {
    let points: [Double]

    init?(samples: [Double]) {
        guard samples.count >= 3, samples.allSatisfy(\.isFinite), let low = samples.min(), let high = samples.max(),
            high > low
        else { return nil }
        points = samples.map { ($0 - low) / (high - low) }
    }

    var body: some View {
        Canvas { context, size in
            var path = Path()
            for (index, point) in points.enumerated() {
                let position = CGPoint(
                    x: 2 + Double(index) / Double(points.count - 1) * (size.width - 4),
                    y: 2 + (1 - point) * (size.height - 4))
                if index == 0 { path.move(to: position) } else { path.addLine(to: position) }
            }
            context.stroke(
                path, with: .color(.accentColor), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
    }
}

private struct MarketQuoteSource: View {
    let instrument: MarketInstrument
    @ObservedObject var feed: PanelFeed<MarketQuote>

    var body: some View {
        Menu(instrument.title) {
            if let quote = feed.value {
                if !quote.sourceTime.isEmpty { Text(quote.sourceTime) }
                if feed.failed, let change = quote.changePercent { Text(instrument.changeText(change)) }
            }
            Link(instrument.source.name, destination: instrument.source.url)
        }
    }
}

extension MarketInstrument {
    fileprivate func changeText(_ change: Double) -> String {
        (self == .bitcoin ? "24h " : "") + String(format: "%+.2f%%", change)
    }
}
