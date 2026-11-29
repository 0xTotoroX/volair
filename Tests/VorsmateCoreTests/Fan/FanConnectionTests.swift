// [INPUT]: 匿名 XPC 监听端、内存风扇快照及在途请求。
// [OUTPUT]: 客户端或助手断开时的错误回执及下一次状态查询。
// [POS]: 使用 Foundation 的实际回调队列，不访问系统助手或硬件。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing
import VorsmateCore

@testable import VorsmateFan

@MainActor
struct FanConnectionTests {
    @Test("在途请求断连后返回 XPC 错误，同一客户端可重新查询", arguments: [false, true])
    func disconnect(peerCloses: Bool) async throws {
        let listener = NSXPCListener.anonymous()
        var connections = 0
        let client = FanConnection {
            connections += 1
            return NSXPCConnection(listenerEndpoint: listener.endpoint)
        }
        let service = try TestFanService {
            if peerCloses {
                NSXPCConnection.current()?.invalidate()
            } else {
                Task { @MainActor in client.invalidate() }
            }
        }
        listener.delegate = service
        listener.resume()
        defer {
            client.invalidate()
            listener.invalidate()
            withExtendedLifetime(service) {}
        }

        #expect(try await client.request(FanCommand(action: .status)).temperature == 42)
        do {
            _ = try await client.request(FanCommand(action: .release))
            Issue.record("在途请求应返回连接错误")
        } catch {
            let error = error as NSError
            #expect(error.domain == NSCocoaErrorDomain)
            #expect([NSXPCConnectionInterrupted, NSXPCConnectionInvalid].contains(error.code))
        }
        #expect(try await client.request(FanCommand(action: .status)).temperature == 42)
        #expect(connections == 2)
    }
}

private final class TestFanService: NSObject, NSXPCListenerDelegate, FanHelperProtocol {
    private let snapshot: Data
    private let disconnect: @Sendable () -> Void

    init(disconnect: @escaping @Sendable () -> Void) throws {
        snapshot = try JSONEncoder().encode(FanSnapshot(temperature: 42))
        self.disconnect = disconnect
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: FanHelperProtocol.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func perform(_ data: Data, reply: @escaping @Sendable (Data?, String?) -> Void) {
        if (try? JSONDecoder().decode(FanCommand.self, from: data).action) == .release {
            disconnect()
        } else {
            reply(snapshot, nil)
        }
    }
}
