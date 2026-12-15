// [INPUT]: 已知本机可执行文件、逐项传入的参数和可选的标准输入。
// [OUTPUT]: 离开主线程读取本机进程的退出状态和回执；只读查询可选择随任务取消。
// [POS]: 本机功能的进程适配器，支持限时运行，不经过 shell。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Darwin
import Foundation
import os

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
        try await execute(executable, arguments, environment: environment, timeout: timeout, input: input)
    }

    static func runCancellable(
        _ executable: URL, _ arguments: [String], environment: [String: String]?, timeout: TimeInterval?
    ) async throws -> LocalToolResult {
        let child = OSAllocatedUnfairLock(initialState: (process: Process?.none, cancelled: false))
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let result = try await execute(
                executable, arguments, environment: environment, timeout: timeout, input: nil,
                didStart: { process in
                    // 取消可能早于进程启动。子进程启动后立即退出。
                    let cancelled = child.withLock { state in
                        if state.cancelled { return true }
                        state.process = process
                        return false
                    }
                    if cancelled && process.isRunning { process.terminate() }
                })
            try Task.checkCancellation()
            return result
        } onCancel: {
            let process = child.withLock { state in
                state.cancelled = true
                return state.process
            }
            if let process, process.isRunning { process.terminate() }
        }
    }

    private static func execute(
        _ executable: URL, _ arguments: [String], environment: [String: String]?, timeout: TimeInterval?, input: Data?,
        didStart: (@Sendable (Process) -> Void)? = nil
    ) async throws -> LocalToolResult {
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
                        didStart?(process)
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
