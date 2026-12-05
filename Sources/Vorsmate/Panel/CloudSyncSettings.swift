// [INPUT]: iCloud 同步状态、各配置版本和面板显隐保护。
// [OUTPUT]: 启用、立即同步、打开目录和按类别恢复备份的原生设置页。
// [POS]: 更多菜单中与功能模块、快捷键同级的设置页。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import UniformTypeIdentifiers
import VorsmateCore

struct CloudSyncSettings: View {
    @ObservedObject var model: CloudSyncModel
    let protectInteraction: (Bool) -> Void
    let back: () -> Void
    @State private var choosingFolder = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: back) { Label("Volair", systemImage: "chevron.left") }
                .buttonStyle(PanelBorderlessButtonStyle())
            HStack {
                Text("iCloud 备份与同步").font(.title2.weight(.semibold))
                Spacer(minLength: 8)
                Button(model.enabled ? "停用" : "启用") { model.setEnabled(!model.enabled) }
                    .buttonStyle(PanelCommandButtonStyle())
                    .disabled(model.busy || model.preview)
                    .accessibilityIdentifier("icloud.toggle")
            }
            if model.enabled {
                PanelSectionCard {
                    VStack(alignment: .leading, spacing: 14) {
                        CloudSyncVersions(title: "应用设置", lane: model.preferences, busy: model.busy) { choice in
                            Task { await model.synchronize(preferencesChoice: choice) }
                        }
                        CloudSyncVersions(title: "遥控器", lane: model.remote, busy: model.busy) { choice in
                            Task { await model.synchronize(remoteChoice: choice) }
                        }
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("文档").font(.callout.weight(.semibold))
                                if let upload = model.documentsUpload {
                                    Text(upload.message ?? "已上传")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 8)
                            Button("打开目录") { model.showFolder() }
                                .buttonStyle(PanelCommandButtonStyle())
                                .disabled(model.documentsUpload == nil)
                        }
                    }
                    .padding(14)
                }
                if let error = model.error {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    if model.error != nil {
                        Button("选择 iCloud 目录") { choosingFolder = true }
                            .buttonStyle(PanelCommandButtonStyle())
                            .disabled(model.busy)
                    }
                    Spacer()
                    Button(model.busy ? "同步中…" : "立即同步") { Task { await model.synchronize() } }
                        .buttonStyle(PanelCommandButtonStyle())
                        .disabled(model.busy)
                        .accessibilityIdentifier("icloud.sync")
                }
            } else {
                Text("在 iCloud Drive 保存应用偏好、遥控器键位和使用文档。")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let folder) = result { model.authorizeFolder(folder) }
        }
        .onChange(of: choosingFolder) { _, active in protectInteraction(active) }
        .onDisappear { if choosingFolder { protectInteraction(false) } }
    }
}

private struct CloudSyncVersions<Value: Codable & Equatable & Sendable>: View {
    let title: String
    @ObservedObject var lane: CloudSyncLane<Value>
    let busy: Bool
    let choose: (ConfigurationJournal<Value>.Choice) -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.callout.weight(.semibold))
                Text(lane.summary).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let result = lane.result {
                let choices = result.history.filter { $0.id != result.current?.id }
                if result.needsChoice || !choices.isEmpty {
                    PanelChoiceMenu(title: "\(title)备份", current: result.needsChoice ? "选择版本" : "恢复") {
                        if result.needsChoice {
                            Button("保留本机设置") { choose(.useLocal) }
                            Divider()
                        }
                        let conflicting = choices.filter { result.heads.contains($0.id) }
                        let previous = choices.filter { !result.heads.contains($0.id) }
                        ForEach(Array((conflicting + previous.prefix(12)).prefix(max(12, conflicting.count))), id: \.id)
                        { revision in
                            let date = revision.date.formatted(
                                .dateTime.month().day().hour().minute().second())
                            Button("\(date) · \(revision.id.uuidString.prefix(4))") { choose(.restore(revision.id)) }
                        }
                    }
                    .disabled(busy || lane.error != nil)
                }
            }
        }
    }
}
