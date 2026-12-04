// [INPUT]: 用户选择的城市、可见面板的天气及行情读数。
// [OUTPUT]: 信息页的天气与行情摘要、换城和报价详情，以及可见的更新失败提示。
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
    @State private var changingCity = false

    private var summary: String {
        guard city != nil else { return "未设城市" }
        guard let reading = feed.value else { return feed.failed ? "暂不可用" : "正在获取" }
        return degrees(reading.temperature) + "C · " + (feed.failed ? "上次数据" : reading.condition)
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
                    title: "天气", symbol: PluginID.weather.symbol, status: summary)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("weather.summary")
            .accessibilityLabel("天气")
            .accessibilityValue(
                [city?.name, summary, expanded ? "已展开" : "已收起"].compactMap { $0 }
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
                            let range = feed.value.flatMap { reading -> String? in
                                guard let low = reading.low, let high = reading.high else { return nil }
                                return "今日 \(degrees(low)) – \(degrees(high))"
                            }
                            Text([summary, range].compactMap { $0 }.joined(separator: " · "))
                                .monospacedDigit()
                        } else {
                            WeatherCityPicker(client: client, protectInteraction: protectInteraction) { location in
                                selectCity(location)
                                changingCity = false
                            }
                        }
                    }
                    .font(.system(size: 13))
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
    let select: (WeatherCity) -> Void
    @State private var query = ""
    @State private var options: [WeatherCity] = []
    @State private var message = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("搜索城市", text: $query).textFieldStyle(.roundedBorder).focused($focused)
                .panelDisclosureFirstRow(.weather)
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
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
        .onChange(of: focused) { _, active in protectInteraction(active) }
        .onDisappear { if focused { protectInteraction(false) } }
        .task(id: query) {
            options = []
            message = ""
            let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.count >= 2 else { return }
            do {
                try await Task.sleep(for: .milliseconds(350))
                let found = try await client.cities(matching: name)
                try Task.checkCancellation()
                options = found
                if found.isEmpty { message = "未找到城市" }
            } catch {
                if !Task.isCancelled { message = "暂时无法搜索城市" }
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
        if failedInstruments.isEmpty { return "" }
        return failedInstruments.count == feeds.count ? "报价更新失败" : "部分报价更新失败"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelActionSummaryRow(
                title: PluginID.markets.title, symbol: PluginID.markets.symbol, status: status,
                statusColor: .red, value: nil, readoutLineLimit: 1,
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

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(instrument.title)
            Spacer(minLength: 6)
            if let quote = feed.value {
                if feed.failed {
                    Text("上次数据").foregroundStyle(.secondary)
                } else if let change = quote.changePercent {
                    Text(instrument.changeText(change)).monospacedDigit().foregroundStyle(.secondary)
                }
                Text(quote.value.formatted(.number.precision(.fractionLength(instrument == .dollarYuan ? 4 : 2))))
                    .fontWeight(.medium)
                    .monospacedDigit()
            } else {
                Text(feed.failed ? "暂不可用" : "正在获取…").foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 13))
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
        (self == .solana ? "24 小时 " : "") + String(format: "%+.2f%%", change)
    }
}
