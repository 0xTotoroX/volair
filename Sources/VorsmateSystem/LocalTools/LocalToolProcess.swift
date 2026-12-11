// [INPUT]: 已知本机可执行文件、逐项传入的参数和可选的标准输入。
// [OUTPUT]: 离开主线程读取本机进程的退出状态和回执，各调用者自行解释。
// [POS]: 本机功能的进程适配器，支持限时运行，不经过 shell。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Darwin
import Foundation

struct LocalToolResult: Sendable {
    let status: Int32
    let output: String
}

enum LocalToolProcess {
    typealias Run = @Sendable (URL, [String]) async throws -> LocalToolResult

    static func run(_ executable: URL, _ arguments: [String]) async throws -> LocalToolResult {
        try await run(executable, arguments, environment: nil)
    }

    static func run(
        _ executable: URL, _ arguments: [String], environment: [String: String]?, timeout: TimeInterval? = nil
    ) async throws -> LocalToolResult {
        try await run(executable, arguments, environment: environment, timeout: timeout, input: nil)
    }

    static func run(
        _ executable: URL, _ arguments: [String], environment: [String: String]?, timeout: TimeInterval?, input: Data?
    ) async throws
        -> LocalToolResult
    {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(
                    with: Result {
                        let process = Process()
                        let output = Pipe()
                        let inputPipe = input.map { _ in Pipe() }
                        process.executableURL = executable
                        process.arguments = arguments
                        if let environment { process.environment = environment }
                        if let inputPipe {
                            process.standardInput = inputPipe
                        } else {
                            process.standardInput = FileHandle.nullDevice
                        }
                        process.standardOutput = output
                        process.standardError = output
                        try process.run()
                        let timer = timeout.map { seconds in
                            let timer = DispatchSource.makeTimerSource(queue: .global())
                            timer.schedule(deadline: .now() + seconds)
                            timer.setEventHandler {
                                if process.isRunning { process.terminate() }
                            }
                            timer.activate()
                            return timer
                        }
                        defer { timer?.cancel() }
                        if let input, let writer = inputPipe?.fileHandleForWriting {
                            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
                            DispatchQueue.global(qos: .userInitiated).async {
                                defer { try? writer.close() }
                                try? writer.write(contentsOf: input)
                            }
                        }
                        let captured = Result { try output.fileHandleForReading.readToEnd() ?? Data() }
                        process.waitUntilExit()
                        return LocalToolResult(
                            status: process.terminationStatus,
                            output: String(decoding: try captured.get(), as: UTF8.self))
                    })
            }
        }
    }
}
