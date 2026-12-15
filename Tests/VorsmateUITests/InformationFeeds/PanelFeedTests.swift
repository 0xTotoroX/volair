// [INPUT]: 有界等待的异步来源替身。
// [OUTPUT]: 切城市、关闭面板与单一来源失败时的读数隔离与样本上限回归。
// [POS]: 天气和行情视图的读取生命周期测试。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Combine
import Foundation
import Testing

@testable import Vorsmate

@MainActor
@Suite("面板信息读数生命周期")
struct PanelFeedTests {
    @Test("清空或取消期间返回的旧结果不能改写当前城市")
    func obsoleteResult() async {
        for cancel in [false, true] {
            let feed = PanelFeed<Int>(interval: .seconds(3600))
            let (stream, continuation) = AsyncStream<Void>.makeStream()
            let (entered, notify) = AsyncStream<Void>.makeStream()
            let task = Task {
                await feed.watch {
                    notify.yield()
                    for await _ in stream { break }
                    return 42
                }
            }
            for await _ in entered { break }
            if cancel { task.cancel() } else { feed.clear() }
            continuation.finish()
            await task.value
            #expect(feed.value == nil && !feed.failed)
        }
    }

    @Test("相同信息和重复失败不会重复通知，相同读数恢复时仍清除错误")
    func avoidsRedundantUpdates() async throws {
        let feed = PanelFeed<Int>(interval: .milliseconds(2))
        var values: [Int] = []
        var failures: [Bool] = []
        let valueObservation = feed.$value.compactMap { $0 }.sink { values.append($0) }
        let failureObservation = feed.$failed.dropFirst().sink { failures.append($0) }
        defer {
            valueObservation.cancel()
            failureObservation.cancel()
        }
        actor Source {
            var reads = 0
            func fetch() throws -> Int {
                reads += 1
                if reads == 3 || reads == 4 { throw URLError(.notConnectedToInternet) }
                return 42
            }
        }
        let source = Source()
        let task = Task { await feed.watch { try await source.fetch() } }
        defer { task.cancel() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while await source.reads < 7 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(3))
        }
        #expect(values == [42, 42])
        #expect(failures == [true, false])
        #expect(feed.failureDescription == nil)
    }

    @Test("行情样本有上限，重复读取不占位，清空后不串数据")
    func boundedHistory() async throws {
        actor Source {
            var remaining = [10, 10, 11, 12, 12, 10, 13]
            func next() throws -> Int {
                guard !remaining.isEmpty else { throw URLError(.notConnectedToInternet) }
                return remaining.removeFirst()
            }
        }
        let feed = PanelFeed<Int>(interval: .milliseconds(2), historyLimit: 4)
        let source = Source()
        let task = Task { await feed.watch { try await source.next() } }
        defer { task.cancel() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !feed.failed && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(3)) }
        #expect(feed.history == [11, 12, 10, 13])
        feed.clear()
        #expect(feed.history.isEmpty)
    }

    @Test("刷新失败仍保留上次成功的读数")
    func retainsLastValue() async {
        let feed = PanelFeed<Int>(interval: .milliseconds(1))
        actor Source {
            var count = 0
            func read() throws -> Int {
                count += 1
                if count == 1 { return 42 }
                throw URLError(.notConnectedToInternet)
            }
        }
        let source = Source()
        let task = Task { await feed.watch { try await source.read() } }
        defer { task.cancel() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !feed.failed && ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(2)) }
        #expect(feed.failed)
        #expect(feed.value == 42)
    }
}
