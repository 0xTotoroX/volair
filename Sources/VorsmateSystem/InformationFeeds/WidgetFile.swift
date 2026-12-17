// [INPUT]: 用户绑定的 JSON 文件路径。
// [OUTPUT]: 限长的普通文件读取和可安全展示的错误。
// [POS]: 自定义信息的本机文件边界，不执行代码、不扫描目录。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Darwin
import Foundation
import VorsmateCore

package enum WidgetFile {
    package static func read(_ path: String) throws -> WidgetSnapshot {
        guard path.hasPrefix("/"), !path.utf8.contains(0),
            URL(fileURLWithPath: path).pathExtension.lowercased() == "json"
        else {
            throw WidgetProblem("请选择本机 JSON 文件")
        }
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else { throw WidgetProblem("无法打开文件，请检查位置或权限") }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            throw WidgetProblem("仅支持普通文件")
        }
        guard info.st_size <= WidgetSnapshot.byteLimit else { throw WidgetProblem("文件超过 64 KB") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try? handle.read(upToCount: WidgetSnapshot.byteLimit + 1) else {
            throw WidgetProblem("无法读取文件")
        }
        return try WidgetSnapshot(data: data)
    }

    package static func load(_ path: String) async -> Result<WidgetSnapshot, WidgetProblem> {
        for attempt in 0...1 {
            do { return .success(try read(path)) } catch {
                if attempt == 1 || Task.isCancelled {
                    return .failure(error as? WidgetProblem ?? WidgetProblem("文件读取失败"))
                }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        return .failure(WidgetProblem("文件读取失败"))
    }
}
