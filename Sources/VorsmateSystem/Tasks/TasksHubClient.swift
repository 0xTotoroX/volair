// [INPUT]: Foundation URLSession、HubRuntimeInfo 与 ReminderTree 模型。
// [OUTPUT]: 本机配对的待办读取、服务构建号、可选原生操作和带原状态核对的写入、目录和移动请求。
// [POS]: VorsmateSystem 待办连接层；仅访问本机回环 Hub，未启动或配置缺失时返回安全错误。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import VorsmateCore

public protocol TasksHubTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTasksHubTransport: TasksHubTransport {
    private let session: URLSession

    // The connector can read EventKit and then fall back to two hierarchy readers.
    public init(timeoutInterval: TimeInterval = 65) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutInterval
        config.timeoutIntervalForResource = timeoutInterval
        self.init(configuration: config)
    }

    public init(configuration: URLSessionConfiguration) {
        self.session = URLSession(configuration: configuration, delegate: LocalHTTPRedirectGuard(), delegateQueue: nil)
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch {
            throw TasksHubError.unreachable
        }
        guard let http = response as? HTTPURLResponse else {
            throw TasksHubError.invalidResponse
        }
        return (data, http)
    }

}

public enum TasksHubError: LocalizedError, Equatable, Sendable {
    case unconfigured
    case unreachable
    case unauthorized
    case invalidResponse
    case httpError(Int)

    public var isOfflineLike: Bool {
        switch self {
        case .unconfigured, .unreachable: true
        case .unauthorized, .invalidResponse, .httpError: false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .unconfigured: "这台 Mac 尚未设置提醒事项连接器。"
        case .unreachable: "提醒事项连接器暂时无法连接。"
        case .unauthorized: "请打开提醒事项连接器，重新连接这台 Mac。"
        case .invalidResponse: "提醒事项连接器返回了无法识别的数据。"
        case .httpError(409): "这条待办已在其他软件中更新，请核对最新内容。"
        case .httpError(let code): "提醒事项连接器未能完成请求（HTTP \(code)）。"
        }
    }
}

public struct TasksHubSnapshot: Sendable {
    public let tree: ReminderTree
    public let connectorBuild: Int?

    public init(tree: ReminderTree, connectorBuild: Int? = nil) {
        self.tree = tree
        self.connectorBuild = connectorBuild
    }
}

public protocol TasksHubClientProtocol: Sendable {
    func change(_ edit: TaskWrite) async throws -> ReminderItem?
    func catalog(_ edit: TaskCatalogEdit) async throws -> String
    func setSection(_ id: String, section: String?) async throws
    func deleteCreated(_ item: ReminderItem) async throws

    func native(_ operation: ReminderOperation) async throws -> ReminderOperationResult
    func fetchSnapshot(includeCompleted: Bool) async throws -> TasksHubSnapshot
    func fetchTree(includeCompleted: Bool) async throws -> ReminderTree
    func setCompleted(itemID: String, completed: Bool) async throws
    func renameItem(itemID: String, title: String, expectedTitle: String) async throws
    func createItem(title: String, listID: String, requestID: UUID) async throws
}

extension TasksHubClientProtocol {
    public func change(_ edit: TaskWrite) async throws -> ReminderItem? {
        switch edit {
        case .add(let title, let notes, let list, let key) where notes.isEmpty:
            try await createItem(title: title, listID: list, requestID: key)
        case .complete(let item, let done): try await setCompleted(itemID: item.id, completed: done)
        case .edit(let original, let title, let notes) where notes == (original.notes ?? ""):
            try await renameItem(itemID: original.id, title: title, expectedTitle: original.title)
        default: throw TasksHubError.httpError(404)
        }
        return nil
    }
    public func catalog(_ edit: TaskCatalogEdit) async throws -> String { throw TasksHubError.httpError(404) }
    public func setSection(_ id: String, section: String?) async throws { throw TasksHubError.httpError(404) }
    public func deleteCreated(_ item: ReminderItem) async throws { throw TasksHubError.httpError(404) }

    public func native(_ operation: ReminderOperation) async throws -> ReminderOperationResult {
        throw TasksHubError.httpError(404)
    }

    public func fetchSnapshot(includeCompleted: Bool) async throws -> TasksHubSnapshot {
        try await TasksHubSnapshot(tree: fetchTree(includeCompleted: includeCompleted))
    }
}

public struct TasksHubClient: TasksHubClientProtocol {
    private let runtimeFileURL: URL?
    private let transport: any TasksHubTransport

    public init(
        runtimeFileURL: URL? = nil,
        transport: any TasksHubTransport = URLSessionTasksHubTransport()
    ) {
        self.runtimeFileURL = runtimeFileURL
        self.transport = transport
    }

    public func fetchTree(includeCompleted: Bool = false) async throws -> ReminderTree {
        let (baseURL, token) = try loadRuntime()
        return try await fetchTree(includeCompleted: includeCompleted, baseURL: baseURL, token: token)
    }

    public func fetchSnapshot(includeCompleted: Bool) async throws -> TasksHubSnapshot {
        let (baseURL, token) = try loadRuntime()
        async let build = connectorBuild(at: baseURL)
        let tree = try await fetchTree(includeCompleted: includeCompleted, baseURL: baseURL, token: token)
        return await TasksHubSnapshot(tree: tree, connectorBuild: build)
    }

    private func connectorBuild(at baseURL: URL) async -> Int? {
        let url = baseURL.appending(path: "api/health")
        guard let data = try? await perform(URLRequest(url: url, timeoutInterval: 8)),
            let health = try? JSONDecoder().decode(ConnectorHealth.self, from: data),
            health.ok, health.service == "reminders-connector", health.protocolVersion == 1,
            let build = health.connectorBuild, build > 0
        else { return nil }
        return build
    }

    private func fetchTree(includeCompleted: Bool, baseURL: URL, token: String) async throws -> ReminderTree {
        guard
            var components = URLComponents(
                url: baseURL.appending(path: "api/reminders/tree"),
                resolvingAgainstBaseURL: false
            )
        else {
            throw TasksHubError.unconfigured
        }
        components.queryItems = [URLQueryItem(name: "include_completed", value: includeCompleted ? "true" : "false")]
        guard let url = components.url else { throw TasksHubError.unconfigured }

        let request = authorizedRequest(url: url, method: "GET", token: token)
        let data = try await perform(request)
        do {
            return try JSONDecoder().decode(ReminderTree.self, from: data)
        } catch {
            throw TasksHubError.invalidResponse
        }
    }

    public func setCompleted(itemID: String, completed: Bool) async throws {
        try await patch(itemID, CompleteItemPayload(completed: completed, expected: ["completed": !completed]))
    }

    public func renameItem(itemID: String, title: String, expectedTitle: String) async throws {
        try await patch(itemID, TitlePayload(title: title, expected: ["title": expectedTitle]))
    }

    private func patch<Payload: Encodable>(_ id: String, _ payload: Payload) async throws {
        let (baseURL, token) = try loadRuntime()
        let url = baseURL.appending(path: "api/reminders/items").appending(path: id)
        var request = authorizedRequest(url: url, method: "PATCH", token: token)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)
        _ = try await perform(request)
    }

    public func createItem(title: String, listID: String, requestID: UUID = UUID()) async throws {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty, !listID.isEmpty else { return }
        let (baseURL, token) = try loadRuntime()
        let url = baseURL.appending(path: "api/reminders/items")
        var request = authorizedRequest(url: url, method: "POST", token: token)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            CreateItemPayload(title: trimmedTitle, listID: listID, requestID: requestID.uuidString.lowercased()))
        _ = try await perform(request)
    }

    public func native(_ operation: ReminderOperation) async throws -> ReminderOperationResult {
        let (baseURL, token) = try loadRuntime()
        var request = authorizedRequest(
            url: baseURL.appending(path: "api/reminders/native"), method: "POST", token: token)
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        request.httpBody = try encoder.encode(operation)
        let data = try await perform(request)
        guard let result = try? JSONDecoder().decode(ReminderOperationResult.self, from: data) else {
            throw TasksHubError.invalidResponse
        }
        return result
    }

    func sendJSON(_ path: String, method: String = "POST", payload: [String: Any]) async throws -> [String: Any] {
        let (baseURL, token) = try loadRuntime()
        var request = authorizedRequest(url: baseURL.appending(path: path), method: method, token: token)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let data = try await perform(request)
        guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TasksHubError.invalidResponse
        }
        return result
    }

    private func loadRuntime() throws -> (URL, String) {
        guard let info = try? HubRuntimeInfo.load(from: runtimeFileURL ?? HubRuntimeInfo.defaultRuntimeURL()),
            let baseURL = info.resolvedBaseURL
        else {
            throw TasksHubError.unconfigured
        }
        return (baseURL, info.token)
    }

    private func authorizedRequest(url: URL, method: String, token: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let (data, http) = try await transport.send(request)
        if http.statusCode == 401 || http.statusCode == 403 {
            throw TasksHubError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            throw TasksHubError.httpError(http.statusCode)
        }
        return data
    }

    private struct ConnectorHealth: Decodable {
        let ok: Bool
        let service: String
        let protocolVersion: Int
        let connectorBuild: Int?
    }

    private struct CompleteItemPayload: Encodable {
        let completed: Bool
        let expected: [String: Bool]
    }

    private struct TitlePayload: Encodable {
        let title: String
        let expected: [String: String]
    }

    private struct CreateItemPayload: Encodable {
        let title: String
        let listID: String
        let requestID: String

        enum CodingKeys: String, CodingKey {
            case title
            case listID = "list_id"
            case requestID = "request_id"
        }
    }
}
