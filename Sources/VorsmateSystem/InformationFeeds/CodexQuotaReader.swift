// [INPUT]: 本机 codex app-server 的标准输入输出协议。
// [OUTPUT]: 当前登录的 account/rateLimits/read 回包，仅接受本次请求。
// [POS]: Agent 额度的只读 Codex 适配器，不打开会话，不读取登录文件。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Darwin
import Foundation

enum CodexQuotaReader {
    private struct Reply: Decodable {
        let id: Int
    }

    static func read(executable: URL) async throws -> Data {
        try Task.checkCancellation()
        let child = Process()
        let input = Pipe()
        let output = Pipe()
        child.executableURL = executable
        child.arguments = ["app-server", "--listen", "stdio://"]
        child.currentDirectoryURL = FileManager.default.temporaryDirectory
        child.standardInput = input
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        let reader = output.fileHandleForReading
        let writer = input.fileHandleForWriting
        let fd = reader.fileDescriptor
        guard fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) == 0 else { throw AgentQuotaError.unavailable }
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        try child.run()
        defer {
            try? writer.close()
            try? reader.close()
            if child.isRunning { child.terminate() }
        }
        let initialize = #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"volair","version":"1"}}}"#
        try writer.write(contentsOf: Data((initialize + "\n").utf8))
        let deadline = ContinuousClock.now.advanced(by: .seconds(12))
        var buffer = Data()
        var bytes = [UInt8](repeating: 0, count: 8192)
        var initialized = false
        // EOF 会让服务丢弃尚未完成的请求，收到本次回复前保持输入管道打开。
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let count = Darwin.read(fd, &bytes, bytes.count)
            if count < 0 && (errno == EAGAIN || errno == EINTR) {
                try await Task.sleep(for: .milliseconds(30))
                continue
            }
            guard count > 0, buffer.count + count < 1_048_576 else { break }
            buffer.append(contentsOf: bytes.prefix(count))
            while let end = buffer.firstIndex(of: 10) {
                let line = Data(buffer[..<end])
                buffer.removeSubrange(...end)
                guard let reply = try? JSONDecoder().decode(Reply.self, from: line) else { continue }
                if !initialized && reply.id == 1 {
                    let request = """
                        {"method":"initialized"}
                        {"id":2,"method":"account/rateLimits/read","params":{}}
                        """
                    try writer.write(contentsOf: Data((request + "\n").utf8))
                    initialized = true
                } else if initialized && reply.id == 2 {
                    return line
                }
            }
        }
        throw AgentQuotaError.unavailable
    }
}
