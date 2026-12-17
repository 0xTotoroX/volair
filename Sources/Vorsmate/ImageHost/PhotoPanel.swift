// [INPUT] 原生图床服务、面板生命周期与本人选择的剪贴板或本地图片。
// [OUTPUT] 工具页中的图床、待办状态、归档重试与本机配置。
// [POS] 共用现有状态项，不注册额外常驻图标。预览不连接外部服务。
// [PROTOCOL] 停用取消轮询，不自动重发失败的公开请求，用户确认后才上传。
import SwiftUI
import VorsmateCore
import VorsmateSystem

@MainActor
final class PhotoPanelModel: ObservableObject, VorsmatePlugin {
    let id = PluginID.imageHost
    let preview: Bool
    @Published private(set) var policy = PhotoPolicy()
    @Published private(set) var domain = ""
    @Published private(set) var jobs = [PhotoJob]()
    @Published private(set) var message = ""
    @Published private(set) var busy = false
    private var active = false
    private var timer: Task<Void, Never>?
    private var generation = UUID()
    init(preview: Bool) { self.preview = preview }
    var waiting: [PhotoJob] { jobs.filter { !$0.cancelled && !$0.cleaned } }
    var summary: String {
        if busy { return "正在处理" }
        if policy.paused { return "已暂停" }
        if !waiting.isEmpty { return "\(waiting.count) 项待处理" }
        if domain.isEmpty { return "请配置 R2" }
        return policy.eagle == nil || !policy.archive ? "未开启归档" : "就绪"
    }
    var registration: PanelPluginRegistration {
        PanelPluginRegistration(
            plugin: self, changes: objectWillChange, indicator: { self.waiting.isEmpty ? .none : .active },
            row: { PhotoPanel(model: self, expanded: $0.expanded) })
    }
    func activate() {
        guard !active else { return }
        active = true
        if preview {
            domain = "img.example.com"
            return
        }
        refresh()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                await self?.collect()
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
            }
        }
    }
    func deactivate() {
        active = false
        timer?.cancel()
        timer = nil
        generation = UUID()
        busy = false
    }
    func panelDidChangeVisibility(_ visible: Bool) { if visible { refresh() } }
    private func collect() async {
        guard active, !preview else { return }
        let work = Task.detached(priority: .utility) { try? ImageService().drain() }
        await withTaskCancellationHandler(operation: { _ = await work.value }, onCancel: { work.cancel() })
        if !Task.isCancelled { refresh() }
    }
    func refresh() {
        guard active, !preview else { return }
        do {
            let service = try ImageService()
            domain = (try? ImageHost().status().domain) ?? ""
            policy = try service.policy()
            jobs = try service.tasks()
        } catch { message = "无法读取本机图床记录" }
    }
    func perform(_ work: @escaping @Sendable () throws -> String) {
        guard active, !preview, !busy else { return }
        busy = true
        message = ""
        let turn = generation
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                do { return try work() } catch ImageFailure.paused { return "已暂停，原件已保留" } catch ImageFailure.eagle {
                    return "请打开已绑定的 Eagle 图库"
                } catch ImageFailure.busy { return "正在处理，请稍后重试" } catch ImageFailure.credentials {
                    return "请检查钥匙串授权"
                } catch ImageFailure.configuration { return "请核对图床目标或绑定" } catch ImageFailure.svg {
                    return "仅支持不含脚本和外部资源的静态 SVG（最多 2 MiB）"
                } catch ImageFailure.format {
                    return "图片格式、尺寸或隐私处理不支持"
                } catch { return "处理失败，请检查网络和原件" }
            }.value
            guard self.active, self.generation == turn else { return }
            self.message = result.hasPrefix("https://") ? "已上传，可复制链接" : result
            self.busy = false
            self.refresh()
        }
    }
    func upload(file: Bool) {
        guard !preview, active, !busy, let target = try? ImageHost().status() else { return }
        let bytes: Data?
        if file {
            let picker = NSOpenPanel()
            picker.allowedContentTypes = [.png, .jpeg, .gif, .webP, .svg]
            guard picker.runModal() == .OK, let url = picker.url else { return }
            bytes = try? Data(contentsOf: url, options: .mappedIfSafe)
        } else {
            let board = NSPasteboard.general
            bytes =
                board.data(forType: NSPasteboard.PasteboardType("public.svg-image")) ?? board.data(forType: .png)
                ?? board.data(forType: NSPasteboard.PasteboardType("public.jpeg"))
                ?? board.data(forType: .tiff).flatMap {
                    NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:])
                }
        }
        guard let bytes, !bytes.isEmpty, bytes.count <= 12 * 1024 * 1024 else {
            message = "请选择 12 MiB 内的图片"
            return
        }
        let ext: String
        do { ext = try ImageHost.validatedExtension(bytes) } catch ImageFailure.svg {
            message = "仅支持不含脚本和外部资源的静态 SVG（最多 2 MiB）"
            return
        } catch {
            message = "图片格式或尺寸不支持"
            return
        }
        let alert = NSAlert()
        alert.messageText = "公开到 \(target.domain)？"
        alert.informativeText = ext == "svg" ? "将原样公开 SVG 源码，持有网址的人可以查看。" : "公开图片会移除隐私元数据。持有网址的人可以查看画面。"
        if let icon = NSImage(data: bytes) { alert.icon = icon }
        alert.addButton(withTitle: "公开上传")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        perform {
            let s = try ImageService()
            let job = try s.stage(bytes, target: target.target)
            return try s.publish(job.id, target: target.target)
        }
    }
    func configure() {
        guard !preview, active, !busy else { return }
        let alert = NSAlert()
        alert.messageText = "配置 Cloudflare R2"
        alert.informativeText = "只保存在本机。更换目标后，需重新确认粘贴方式。"
        let fields: [NSTextField] = [
            NSTextField(), NSTextField(), NSTextField(), NSSecureTextField(), NSSecureTextField(),
        ]
        let stack = NSStackView(views: fields)
        stack.orientation = .vertical
        for (field, placeholder) in zip(fields, ["账户 ID", "存储桶", "公开域名", "Access Key ID", "Secret Access Key"]) {
            field.placeholderString = placeholder
            field.widthAnchor.constraint(equalToConstant: 310).isActive = true
        }
        stack.frame = NSRect(x: 0, y: 0, width: 310, height: 150)
        alert.accessoryView = stack
        alert.addButton(withTitle: "保存到本机")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let values = fields.map { $0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
        perform {
            try ImageHost().configure(
                account: values[0], bucket: values[1], domain: values[2], access: values[3], secret: values[4])
            try ImageService().setPaste("confirm")
            return "配置已保存，首次上传时验证"
        }
    }
}
struct PhotoPanel: View {
    @ObservedObject var model: PhotoPanelModel
    @Binding var expanded: Bool
    @Environment(\.panelRowHorizontalPadding) private var padding
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelActionSummaryRow(
                title: model.id.title, symbol: model.id.symbol, status: model.summary, value: nil,
                pending: model.busy, summaryIdentifier: "imageHost.expand",
                open: {
                    expanded.toggle()
                    model.refresh()
                }
            ) {
                Menu("操作") {
                    Button("上传剪贴板图片…") { model.upload(file: false) }
                    Button("选择图片上传…") { model.upload(file: true) }
                    if let folder = model.policy.eagle?.folder {
                        Button("打开 Eagle 图床") {
                            if let url = URL(string: "eagle://folder/" + folder) { NSWorkspace.shared.open(url) }
                        }
                    }
                    Divider()
                    Button(model.policy.paused ? "恢复处理" : "暂停处理") {
                        model.perform {
                            try ImageService().setPolicy { $0.paused.toggle() }
                            return ""
                        }
                    }
                    Button("配置 R2…") { model.configure() }
                    Button("绑定当前 Eagle 图库") {
                        model.perform {
                            _ = try ImageService().bindEagle()
                            return "图库已绑定"
                        }
                    }
                    Button(model.policy.archive ? "暂停 Eagle 归档" : "恢复 Eagle 归档") {
                        model.perform {
                            try ImageService().setPolicy { $0.archive.toggle() }
                            return ""
                        }
                    }
                }.disabled(model.preview || model.busy)
            }
            if expanded {
                PanelInlineCard {
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent("R2", value: model.domain.isEmpty ? "未配置" : model.domain)
                        LabeledContent(
                            "Eagle",
                            value: model.policy.eagle == nil ? "未绑定" : model.policy.archive ? "资源库 / 图床" : "已暂停")
                        Picker(
                            "粘贴图片",
                            selection: Binding(
                                get: { model.policy.paste },
                                set: { mode in
                                    model.perform {
                                        try ImageService().setPaste(mode)
                                        return ""
                                    }
                                })
                        ) {
                            Text("自动公开").tag("auto")
                            Text("每次确认").tag("confirm")
                            Text("仅本地").tag("local")
                        }.disabled(model.preview || model.busy)
                        Text(
                            "待上传 \(model.waiting.filter{$0.url==nil}.count) · 待归档 \(model.waiting.filter{!$0.archived}.count)"
                        )
                        .foregroundStyle(.secondary)
                        if !model.message.isEmpty { Text(model.message) }
                        ForEach(Array((model.waiting + model.jobs.filter { $0.cleaned && !$0.cancelled }).prefix(4))) {
                            job in
                            HStack {
                                Text(String(job.sha.prefix(8))).monospaced()
                                Spacer()
                                if let link = job.url {
                                    Button("复制链接") {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(link, forType: .string)
                                    }
                                } else {
                                    Button("重试上传") {
                                        model.perform { try ImageService().retry(job.id, expected: job.target) }
                                    }
                                }
                                if !job.cleaned {
                                    Button("补收") {
                                        model.perform {
                                            try ImageService().archive(job.id)
                                            return ""
                                        }
                                    }
                                }
                            }
                        }
                    }.panelDisclosureFirstRow(.imageHost)
                }.padding(.horizontal, padding).padding(.bottom, 12)
            }
        }
    }
}
