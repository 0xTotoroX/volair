// [INPUT]: A reminder's attachment IDs and paired connector.
// [OUTPUT]: Lazy previews with explicit, identity-checked removal.
// [POS]: Project task row popover. See Vorsmate/AGENTS.md.
import SwiftUI
import VorsmateCore
import VorsmateSystem

struct TaskPictures: View {
    @ObservedObject var model: TasksModel
    let item: ReminderItem
    let ids: [String]
    let removable: Bool
    @State private var open = false
    @State private var images: [String: NSImage] = [:]
    @State private var failed: Set<String> = []
    @State private var pending: String?

    var body: some View {
        Button {
            open.toggle()
        } label: {
            Label(ids.count.formatted(), systemImage: "photo")
                .font(.callout)
        }
        .buttonStyle(.borderless)
        .help("查看图片附件")
        .accessibilityLabel("查看 \(ids.count) 张图片")
        .padding(.top, 7)
        .popover(isPresented: $open) {
            ScrollView {
                LazyVStack {
                    ForEach(ids, id: \.self) { id in
                        if let image = images[id] {
                            Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 182)
                        } else if failed.contains(id) {
                            Button("重新读取图片") { failed.remove(id) }
                        } else {
                            ProgressView().controlSize(.small).task {
                                let image = await model.preview(item, imageID: id)
                                guard !Task.isCancelled else { return }
                                if let image { images[id] = image } else { failed.insert(id) }
                            }
                        }
                        if removable {
                            Button("移除图片", role: .destructive) { pending = id }
                                .disabled(model.mutating || images[id] == nil)
                        }
                    }
                }
                .padding(12)
            }
            .frame(width: 268, height: 248)
            .confirmationDialog(
                "从 Apple 提醒事项中删除这张图片？",
                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                titleVisibility: .visible, presenting: pending
            ) { id in
                Button("删除", role: .destructive) {
                    var op = ReminderOperation("removeImage", item: item)
                    op.imageId = id
                    op.expectedImages = ids
                    model.changeNative(op)
                }
            }
            .onDisappear {
                images.removeAll()
                failed.removeAll()
                pending = nil
            }
        }
    }
}
