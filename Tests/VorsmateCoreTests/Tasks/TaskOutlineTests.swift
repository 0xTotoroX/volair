// [INPUT]: 合成的双账户清单、原生层级和仅内存的连接器回执。
// [OUTPUT]: 目录范围、完成过滤、搜索、跨列表权限与请求契约回归。
// [POS]: 待办规则和系统适配测试，见 VorsmateCoreTests/AGENTS.md。
import Foundation
import Testing
import VorsmateCore
import VorsmateSystem

@Suite("全部提醒事项的目录和写入")
struct TaskOutlineTests {
    private func fixture() throws -> TaskOutline {
        let data = Data(
            #"""
            {"accounts":[{"name":"A","groups":[{"name":"Project","id":"p"},{"name":"生活","id":"h"},{"name":"空群组","id":"z"}],"lists":[
              {"name":"列表","id":"L","parent_group_id":"P","sections":[{"id":"s","name":"分区"}],"items":[
                {"id":"ROOT","title":"任务","section_id":"S","list_id":"l","completed":false},
                {"id":"CH","title":"随父任务","notes":"查找内容","completed":false},
                {"id":"OLD","title":"完成","completed":true},
                {"id":"HIDDEN","title":"保留子任务身份","completed":false},
                {"id":"LAST","title":"最后一项","section_id":"s","completed":false}]},
              {"name":"空列表","id":"B","parent_group_id":"h"},
              {"name":"只读","id":"C","writable":false}]},
              {"name":"B","groups":[{"name":"生活","id":"other"}],"lists":[{"name":"列表","id":"D","parent_group_id":"other"}]}],
              "section_membership_fresh":true}
            """#.utf8)
        let tree = try JSONDecoder().decode(ReminderTree.self, from: data)
        let layout = try JSONDecoder().decode(
            ReminderExtras.self,
            from: Data(
                #"{"version":"1","parents":{"root":"","ch":"root","old":"","hidden":"old","last":""},"canParent":true,"order":["root","ch","old","last","hidden"],"canMove":true}"#
                    .utf8))
        return TaskOutline(tree: tree, layouts: ["l": layout, "b": layout, "c": layout, "d": layout])
    }
    @Test("同名群组分开显示，空目录与未分组列表保留，身份编解码不丢失")
    func directory() throws {
        let outline = try fixture()
        #expect(outline.groups.map(\.id) == ["p", "h", "z", "other", "volair:ungrouped"])
        #expect(outline.groups.map(\.name).count == Set(outline.groups.map(\.name)).count)
        #expect(outline.groups.last?.lists.map(\.id) == ["C"])
        #expect(outline.groups[2].reference == "L")
        #expect(ProjectTasksProjection.project(from: outline.tree, groupName: nil).projectLists.count == 4)
        #expect(try JSONDecoder().decode(ReminderTree.self, from: JSONEncoder().encode(outline.tree)) == outline.tree)
    }

    @Test("子任务沿用父项分区，搜索保留层级，父项已完成时不提升未完成子项")
    func sectionAndCompletion() throws {
        let outline = try fixture()
        let section = try #require(outline.sections("L").last)
        #expect(section.section?.id == "s")
        #expect(section.items.map(\.id) == ["ROOT", "LAST"])
        #expect(section.items.first?.children.map(\.id) == ["CH"])
        #expect(outline.sections("L", query: "查找").last?.items.map(\.id) == ["ROOT"])
        #expect(outline.sections("L").first?.items.isEmpty == true)
        #expect(outline.sections("L", completed: true).first?.items.map(\.id) == ["OLD"])
    }

    @Test("缩进只认上一同级，禁止跨账户、只读、循环和三级嵌套")
    func moves() throws {
        let outline = try fixture()
        let row = try #require(outline.item("LAST"))
        let parent = try #require(outline.item("ROOT"))
        #expect(outline.indentTarget(row) == parent)
        #expect(outline.canPlace(row, at: .init(list: "L", section: "s", parent: "ROOT")))
        #expect(!outline.canPlace(row, at: .init(list: "L", parent: "CH")))
        #expect(!outline.canPlace(row, at: .init(list: "L", section: "s", parent: "LAST")))
        #expect(!outline.canPlace(parent, at: .init(list: "L", section: "s", parent: "LAST")))
        #expect(outline.canPlace(row, at: .init(list: "B")))
        #expect(!outline.canPlace(row, at: .init(list: "C")))
        #expect(!outline.canPlace(row, at: .init(list: "D")))
    }
}

extension TaskOutlineTests {
    @Test("跨列表先核对同账户和快照，拒绝异常回执，撤销新增使用带身份校验的移除")
    func checkedWrite() async throws {
        let runtime = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data(#"{"port":41937,"token":"fixture"}"#.utf8).write(to: runtime)
        defer { try? FileManager.default.removeItem(at: runtime) }
        let mock = MockTasksHubTransport()
        let client = TasksHubClient(runtimeFileURL: runtime, transport: mock)
        let row = ReminderItem(id: "A", title: "title", notes: "notes", listID: "L")
        let transfer = TaskWrite.transfer(row, "D")
        let twoAccounts =
            #"{"calendars":[{"id":"L","writable":true,"source":"1"},{"id":"D","writable":true,"source":"2"}]}"#
        let snapshot =
            #"{"reminders":[{"id":"A","calendarId":"L","externalId":"apple","marker":null,"readOnly":false,"recurring":false,"fields":{"title":"title","notes":"notes","completed":false}}]}"#
        let item = #"{"id":"A","list_id":"D","title":"title","notes":"notes","completed":false}"#
        await mock.enqueue(statusCode: 200, data: Data(twoAccounts.utf8))
        await #expect(throws: TasksHubError.httpError(409)) { try await client.change(transfer) }
        #expect(await mock.recordedRequests().count == 1)
        let sameAccount = twoAccounts.replacingOccurrences(of: "\"2\"", with: "\"1\"")
        for payload in [sameAccount, snapshot, item, snapshot, #"{"deleted":true,"id":"A"}"#] {
            await mock.enqueue(statusCode: 200, data: Data(payload.utf8))
        }
        let saved = try await client.change(transfer)
        #expect(saved?.listID == "D")
        try await client.deleteCreated(row)
        let requests = await mock.recordedRequests()
        #expect(requests.map(\.httpMethod) == ["POST", "POST", "POST", "PATCH", "POST", "POST"])
        let data = try #require(requests[3].httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["list_id"] as? String == "D")
        let fields = try #require(body["expected"] as? [String: Any])
        #expect(fields["notes"] as? String == "notes")
        let remove = try #require(requests.last?.httpBody)
        let deletion = try #require(JSONSerialization.jsonObject(with: remove) as? [String: Any])
        let intent = try #require(deletion["intent"] as? [String: Any])
        #expect(intent["action"] as? String == "deleteBoth")
        #expect((intent["expected"] as? [String: Any])?["externalId"] as? String == "apple")
        await mock.enqueue(statusCode: 200, data: Data(item.utf8))
        await #expect(throws: TasksHubError.invalidResponse) {
            try await client.change(.add("other", "notes", "D", UUID()))
        }
    }
}
