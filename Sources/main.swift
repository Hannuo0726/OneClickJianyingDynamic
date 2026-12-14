import AppKit
import ApplicationServices
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

enum Delivery {
    case jianyingDraft
    case mp4(music: URL, output: URL)
}

enum JobResult {
    case draft(name: String)
    case mp4(URL)
}

struct Job {
    let clip: URL
    let caption: String
    let delivery: Delivery
    let existingDraft: String?
}

struct JobError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

@MainActor final class EditorModel: ObservableObject {
    @Published var clip: URL?
    @Published var caption = ""
    @Published var music: URL?
    @Published var addMusicLater = false
    @Published var continueDraft = false
    @Published var draftName = ""
    @Published var folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Desktop/素材", isDirectory: true)
    @Published var status = ""
    @Published var output: URL?
    @Published var running = false

    func pick(_ types: [UTType], folder: Bool = false) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = !folder
        panel.canChooseDirectories = folder
        panel.allowedContentTypes = types
        return panel.runModal() == .OK ? panel.url : nil
    }

    func finishTransitions() {
        let draft = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        let caption = self.caption
        guard let clip, !draft.isEmpty, !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            status = "请选择原视频，并填写草稿副本名称和已有文案。"
            return
        }
        guard AXIsProcessTrusted() else {
            status = "请开启小工具的辅助功能授权后重试。"
            AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            return
        }
        running = true
        status = "正在核对「\(draft)」并补转场。"
        Task {
            do {
                let plan = try await TimelineMedia.plan(for: clip)
                try await Task.detached {
                    try Jianying().finishTransitions(draft: draft, caption: caption, plan: plan)
                }.value
                status = "已保存并重新打开「\(draft)」，核对到 \(plan.cuts.count) 个转场。"
            } catch {
                status = error.localizedDescription
            }
            running = false
        }
    }

    func start() {
        guard let clip, !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            status = "请先选择短视频并填写文案。"
            return
        }
        let delivery: Delivery
        if addMusicLater {
            delivery = .jianyingDraft
        } else {
            guard let music else {
                status = "请选择本地音乐，或勾选「稍后在剪映里加音乐」。"
                return
            }
            let date = DateFormatter()
            date.dateFormat = "yyyyMMdd-HHmmss"
            let name = "成片-\(date.string(from: .now))-\(UUID().uuidString.prefix(4)).mp4"
            delivery = .mp4(music: music, output: folder.appendingPathComponent(name))
        }
        guard AXIsProcessTrusted() else {
            status = "请在系统设置 → 隐私与安全性 → 辅助功能中允许「剪映一键出片动态版」控制剪映，然后再点开始。"
            AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            return
        }
        let existingDraft = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !addMusicLater || !continueDraft || !existingDraft.isEmpty else {
            status = "请输入要继续的副本名称。"
            return
        }
        let job = Job(clip: clip, caption: caption, delivery: delivery,
                      existingDraft: addMusicLater && continueDraft ? existingDraft : nil)
        self.output = nil
        running = true
        status = "正在检查素材"
        Task {
            do {
                let plan = try await TimelineMedia.plan(for: job.clip)
                if case let .mp4(music, output) = job.delivery {
                    let sound = AVURLAsset(url: music)
                    let audioTime = try await sound.load(.duration).seconds
                    guard try await !sound.loadTracks(withMediaType: .audio).isEmpty,
                          audioTime >= plan.seconds else {
                        throw JobError("请选择至少 \(String(format: "%.2f", plan.seconds)) 秒的音乐。")
                    }
                    guard FileManager.default.fileExists(atPath: output.deletingLastPathComponent().path) else {
                        throw JobError("请先选择已存在的导出文件夹。")
                    }
                }
                status = "正在按素材时长准备循环视频。"
                let mediaDirectory = try FileManager.default.url(
                    for: .applicationSupportDirectory, in: .userDomainMask,
                    appropriateFor: nil, create: true
                ).appendingPathComponent("OneClickJianying/动态素材/" + UUID().uuidString, isDirectory: true)
                let media = try await Task.detached {
                    try await TimelineMedia.prepare(job.clip, plan: plan, in: mediaDirectory)
                }.value
                status = "计划制作 \(String(format: "%.2f", plan.seconds)) 秒、\(plan.cuts.count + 1) 段。剪映正在处理，请勿切换窗口。"
                let result = try await Task.detached {
                    try Jianying().run(job, media: media, plan: plan)
                }.value
                switch result {
                case .draft(let name):
                    status = "已保存并重新打开剪映草稿「\(name)」。请点「音频」选歌，再导出 MP4。"
                case .mp4(let file):
                    self.output = file
                    status = "导出成功"
                }
            } catch {
                status = error.localizedDescription
            }
            running = false
        }
    }
}

struct ContentView: View {
    @StateObject var model = EditorModel()
    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            Text("剪映一键出片动态版").font(.largeTitle.weight(.semibold))
            input("短视频", choice: model.clip?.lastPathComponent, placeholder: "选一条短视频") {
                model.clip = model.pick([.movie])
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("画面文案").font(.headline)
                TextEditor(text: $model.caption).font(.body).frame(height: 115)
                    .scrollContentBackground(.hidden)
                    .padding(6).background(.background, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
            }
            Toggle("稍后在剪映里加音乐", isOn: $model.addMusicLater)
                .disabled(model.running)
            if model.addMusicLater {
                Toggle("继续已有草稿副本", isOn: $model.continueDraft).disabled(model.running)
                if model.continueDraft {
                    TextField("剪映本地草稿中的完整副本名称", text: $model.draftName)
                        .textFieldStyle(.roundedBorder).disabled(model.running)
                    Button("给已分割草稿补转场", action: model.finishTransitions).disabled(model.running)
                }
                Text("做好画面和文案后停在剪映草稿。选好曲库音乐后，由你导出 MP4。")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                input("背景音乐", choice: model.music?.lastPathComponent, placeholder: "选择本次音乐") {
                    model.music = model.pick([.audio])
                }
                input("导出位置", choice: model.folder.path, placeholder: "选择文件夹") {
                    if let directory = model.pick([], folder: true) { model.folder = directory }
                }
            }
            LabeledContent("成片时长", value: "25～30 秒")
            Text("动态片段测试版 · 使用剪映本地样板。")
                .font(.footnote).foregroundStyle(.secondary)
            Divider()
            HStack(spacing: 12) {
                let actionTitle = model.addMusicLater
                    ? (model.continueDraft ? "继续制作草稿" : "制作剪映草稿") : "开始出片"
                Button(actionTitle, action: model.start).buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction).disabled(model.running)
                if model.running { ProgressView().controlSize(.small) }
                if let file = model.output {
                    Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                }
            }
            if !model.status.isEmpty {
                Text(model.status).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .padding(26)
        .frame(width: 560)
    }

    func input(_ label: String, choice: String?, placeholder: String, action: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                Text(label).font(.headline)
                Text(choice ?? placeholder).foregroundStyle(.secondary).lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button("选择…", action: action).disabled(model.running)
        }
    }
}

@main struct OneClickApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }.windowResizability(.contentSize)
    }
}
