#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

struct RestoreControls: View {
    @State private var importing = false
    @State private var busy = false
    @State private var preview: LibraryRestore?
    @State private var message: String?
    @State private var staged = FileManager.default.fileExists(atPath: LibraryRestore.pending.path)

    var body: some View {
        Button {
            if staged {
                do {
                    try FileManager.default.removeItem(at: LibraryRestore.pending)
                    staged = false
                } catch { message = error.localizedDescription }
            } else { importing = true }
        } label: {
            if busy { ProgressView("正在处理备份…") }
            else if staged { Label("取消待恢复的备份", systemImage: "xmark.circle") }
            else { Label("从备份恢复", systemImage: "square.and.arrow.down") }
        }
        .disabled(busy)
        .accessibilityIdentifier("restoreLibraryBackup")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .plainText, .data]) { result in
            busy = true
            Task { @MainActor in
                defer { busy = false }
                do { preview = try await LibraryRestore.preview(result.get()) }
                catch { message = error.localizedDescription }
            }
        }
        .alert("恢复备份？", isPresented: Binding(get: { preview != nil }, set: { if !$0 { preview = nil } }), presenting: preview) { backup in
            Button("确认恢复") {
                busy = true
                Task { @MainActor in
                    defer { busy = false }
                    do {
                        try await backup.stage()
                        staged = true
                    } catch { message = error.localizedDescription }
                }
            }
            Button("取消", role: .cancel) {}
        } message: { backup in
            Text("\(backup.summary)下次启动会合并歌单和收藏，应用备份偏好，并按备份启用新增的 LX 脚本。请仅恢复可信文件。下载的音频需重新下载。")
        }
        .alert("恢复失败", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("关闭", role: .cancel) {}
        } message: { Text(message ?? "") }
        if staged { Text("请从多任务界面关闭 iMusic 后重新打开，完成恢复。") .font(.footnote) }
    }
}
#endif
