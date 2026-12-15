// [INPUT]: iCloud 同步状态、各配置版本和面板显隐保护。
// [OUTPUT]: 启用、立即同步、打开目录和按类别恢复备份的支持遥控器的设置页。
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
                .panelTarget("icloud.back", action: back)
            HStack {
                Text("iCloud 备份与同步").font(.title2.weight(.semibold))
                Spacer(minLength: 8)
                Button(model.enabled ? "停用" : "启用") { model.setEnabled(!model.enabled) }
                    .buttonStyle(PanelCommandButtonStyle())
                    .panelTarget("icloud.toggle") { model.setEnabled(!model.enabled) }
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
                            .panelTarget("icloud.choose", row: "cloud.actions") { choosingFolder = true }
                            .disabled(model.busy)
                    } else {
                        Button("打开目录") { model.showFolder() }
                            .buttonStyle(PanelCommandButtonStyle())
                            .panelTarget("icloud.open", row: "cloud.actions", action: model.showFolder)
                            .disabled(!model.folderReady)
                    }
                    Spacer()
                    Button(model.busy ? "同步中…" : "立即同步") { Task { await model.synchronize() } }
                        .buttonStyle(PanelCommandButtonStyle())
                        .panelTarget("icloud.sync", row: "cloud.actions", primary: false) {
                            Task { await model.synchronize() }
                        }
                        .disabled(model.busy)
                        .accessibilityIdentifier("icloud.sync")
                }
            } else {
                Text("在 iCloud Drive 保存应用偏好和遥控器键位。")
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

    private func version(_ date: Date, _ id: UUID) -> String {
        "\(date.formatted(.dateTime.month().day().hour().minute().second())) · \(id.uuidString.prefix(4))"
    }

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
                    let conflicting = choices.filter { result.heads.contains($0.id) }
                    let previous = choices.filter { !result.heads.contains($0.id) }
                    let revisions = Array((conflicting + previous.prefix(12)).prefix(max(12, conflicting.count)))
                    PanelChoiceMenu(title: "\(title)备份", current: result.needsChoice ? "选择版本" : "恢复") {
                        if result.needsChoice {
                            Button("保留本机设置") { choose(.useLocal) }
                            Divider()
                        }
                        ForEach(revisions, id: \.id) { revision in
                            Button(version(revision.date, revision.id)) { choose(.restore(revision.id)) }
                        }
                    }
                    .panelChoices("cloud." + title) {
                        if result.needsChoice { RemoteOption("保留本机设置") { choose(.useLocal) } }
                        ForEach(revisions, id: \.id) { revision in
                            RemoteOption(version(revision.date, revision.id)) { choose(.restore(revision.id)) }
                        }
                    }
                    .disabled(busy || lane.error != nil)
                }
            }
        }
    }
}
