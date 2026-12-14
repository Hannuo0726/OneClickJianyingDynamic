import AppKit
import ApplicationServices
import AVFoundation

final class Jianying {
    private var application: NSRunningApplication?
    private var root: AXUIElement!
    private let systemAccessibility = AXUIElementCreateSystemWide()
    private let files = FileManager.default
    private let template = "12月11日"
    private let bundleIdentifier = "com.lemon.lvpro"
    private let cardsPerRow = 8
    private var stage = "查找样板"

    private struct DraftIndex: Decodable {
        let all_draft_store: [DraftEntry]
    }

    private struct DraftEntry: Decodable {
        let draft_name: String
        let draft_is_invisible: Bool?
        let tm_draft_removed: Int64?
        let tm_duration: Int64?
    }

    func run(_ job: Job, media: URL, plan: DynamicTimeline) throws -> JobResult {
        try connectToEditor()
        // Always identify the draft on the homepage before making any timeline changes.
        if editorWindows().contains(where: { text($0).contains("TimeLineRulerAdsorb") }) {
            try key(13, flags: .maskCommand)
            try require("HomePageStartProjectDesp")
        }
        let draft: String
        if let existing = job.existingDraft {
            guard isTemplateCopy(existing), try localDraftNames().contains(existing) else {
                throw JobError("本地草稿里找不到这个样板副本，请核对完整名称。")
            }
            draft = existing
        } else {
            draft = try copyTemplate()
        }
        do {
            return try edit(job, draft: draft, media: media, plan: plan)
        } catch {
            throw JobError("草稿「\(draft)」已保留。进行到「\(stage)」时停止。\(error.localizedDescription)")
        }
    }

    private func edit(_ job: Job, draft: String, media: URL, plan: DynamicTimeline) throws -> JobResult {
        stage = "打开并核对草稿副本"
        try openDraftCard(draft)
        try require("TimeLineRulerAdsorb")
        try openExport(draft: draft)
        try click([1012,1385], in: [1280,1440])
        try waitForEditorReady()

        stage = "核对样板轨道"
        _ = try wait("样板文案轨") { nodes in
            nodes.compactMap {
                self.stringAttribute($0, kAXValueAttribute)
            }.first { $0.contains("MTLSText:") }
        }
        let anchorEnd = 131
        let scale = try rulerScale()
        let positions = (0..<6).map { 366 + Double($0 * anchorEnd + anchorEnd / 2) * scale }
        if job.existingDraft != nil {
            for (index, x) in positions.enumerated() {
                stage = "核对副本的第 \(index + 1) 个样板片段"
                try checkVideo(at: x)
            }
        } else {
            try checkVideo(at: positions[0])
        }
        stage = "写入自定义文案"
        try editCaption(job.caption)
        stage = "移除样板配乐"
        let soundtrackPoint = [570.0, 1544.0]
        let soundtrack = try timelineMenu(at: soundtrackPoint, expecting: [.audio, .empty])
        if soundtrack == .audio {
            try contextCommand("删除", alongside: "打开文件所在位置", excluding: "替换片段")
            try dismissTimelineMenu()
            try checkEmpty(at: soundtrackPoint)
        } else {
            try dismissTimelineMenu()
        }

        // Keep the caption locked while removing the five sample clips after
        // the anchor. Deleting from right to left leaves earlier cuts in place.
        stage = "保护文案轨"
        try click([94,1313], in: [3054,1758])
        do {
            for (index, x) in positions.enumerated().reversed() where index > 0 {
                stage = "移除第 \(index + 1) 个样板片段"
                _ = try timelineMenu(at: [x,1416], expecting: [.video])
                try contextCommand("删除", alongside: "替换片段")
                try dismissTimelineMenu()
                try checkEmpty(at: [x,1416])
            }
        } catch {
            try? dismissTimelineMenu()
            try? click([94,1313], in: [3054,1758])
            throw error
        }
        try click([94,1313], in: [3054,1758])
        try require("MTLSText:" + captionLine(job.caption))
        try checkVideo(at: positions[0])
        try checkEmpty(at: [positions[1],1416])

        stage = "导入并替换循环素材"
        _ = try timelineMenu(at: [positions[0],1416], expecting: [.video])
        try contextCommand("替换片段")
        try choose(media)
        _ = try wait("替换预览窗口", timeout: 15) { _ in
            self.window(matching: [1448,1192])
        }
        try click([1341,1120], in: [1448,1192])
        try waitForEditorReady()
        try confirmMedia(media)
        stage = "延长主视频至计划时长"
        try click([2644,1014], in: [3054,1758])
        let newScale = try rulerScale()
        let videoEnd = 366 + Double(plan.totalFrames) * newScale
        guard videoEnd < 2980 else {
            throw JobError("缩放后仍无法显示整条时间线。")
        }
        try click([366 + Double(anchorEnd / 2) * newScale,1416], in: [3054,1758])
        // A small overshoot lets the source endpoint limit the extension.
        // The prepared media ends at the planned frame.
        try drag([366 + Double(anchorEnd) * newScale - 2,1416], to: [videoEnd + 8,1416])
        try checkVideo(at: videoEnd - max(5, newScale * 2))
        try checkEmpty(at: [videoEnd + max(7, newScale * 3),1416])
        let sampleCaptionFrames = 786
        if plan.totalFrames != sampleCaptionFrames {
            stage = "按帧对齐文案末尾"
            if plan.totalFrames > sampleCaptionFrames {
                // Extend past the destination so the trim command can place
                // the caption edge at the verified playhead frame.
                let previousEnd = 366 + Double(sampleCaptionFrames) * newScale
                try click([500,1313], in: [3054,1758])
                try drag([previousEnd - 2,1313], to: [videoEnd + 24,1313])
            }
            try seek(plan.totalFrames, scale: newScale)
            try click([500,1313], in: [3054,1758])
            try confirmCaption(job.caption, step: "选中待裁剪的文案")
            try require("currentProgress|" + DynamicTimeline.timecode(plan.totalFrames))
            try require("cutRight")
            try click([558,1014], in: [3054,1758])
        }
        try checkEnd(plan.totalFrames)

        stage = "按原视频循环位置分割"
        for cut in plan.cuts.reversed() {
            try seek(cut, scale: newScale)
            try click([366 + Double(max(2, cut / 2)) * newScale,1416], in: [3054,1758])
            try require("currentProgress|" + DynamicTimeline.timecode(cut))
            try click([414,1014], in: [3054,1758])
        }
        try applyTransitions(plan, scale: newScale)
        stage = "核对文案覆盖范围"
        try click([videoEnd - max(5, newScale * 2),1313], in: [3054,1758], count: 2)
        try confirmCaption(job.caption, step: "最后一帧附近的文案")
        try key(53)
        try checkEnd(plan.totalFrames)
        try click([368,1062], in: [3054,1758])
        try key(115)
        if case .jianyingDraft = job.delivery {
            try saveDraft(draft, caption: job.caption, media: media, plan: plan)
            return .draft(name: draft)
        }
        guard case let .mp4(music, output) = job.delivery else {
            throw JobError("找不到导出选项。")
        }
        try click([66,105], in: [3054,1758])
        stage = "导入配乐"
        try openImport()
        try choose(music)
        try click([540,207], in: [3054,1758])
        try key(0, flags: .maskCommand)
        try paste(music.lastPathComponent)
        try key(36)
        _ = try wait("搜索到指定音乐") { nodes in
            nodes.first {
                let label = self.text($0)
                return (label.removingPercentEncoding ?? label)
                    .precomposedStringWithCanonicalMapping
                    .contains(music.lastPathComponent.precomposedStringWithCanonicalMapping + ".apply")
            }
        }
        // 素材面板使用网格视图，添加按钮位于第一张卡片右下角。
        try click([368,1071], in: [3054,1758])
        try key(115)
        try require("currentProgress|00:00:00:00")
        try click([446,447], in: [3054,1758])
        try require("cutRight")
        try seek(plan.totalFrames, scale: newScale)
        try require("currentProgress|" + DynamicTimeline.timecode(plan.totalFrames))
        try click([558,1017], in: [3054,1758])
        try click([368,1071], in: [3054,1758])
        try key(115)
        try require("currentProgress|00:00:00:00")
        try key(119)
        try require("currentProgress|" + DynamicTimeline.timecode(plan.totalFrames))

        stage = "导出 MP4"
        try openExport(draft: draft)
        try click([1027,200], in: [1280,1440])
        try key(0, flags: .maskCommand)
        try paste(output.deletingPathExtension().lastPathComponent)
        try click([1218,276], in: [1280,1440])
        try choose(output.deletingLastPathComponent(), folder: true)
        let exportName = try wait("MP4 导出路径") { nodes in
            nodes.first {
                self.text($0).contains("ExportFileNameInput") && self.text($0).contains(output.path)
            }
        }
        guard text(exportName).contains(".mp4"), !files.fileExists(atPath: output.path) else {
            throw JobError("导出路径或格式不符合预期，已停在剪映导出页。")
        }
        let backup = try wait("本地导出设置") { nodes in
            nodes.first { self.text($0).contains("automationbackupCheckBox") && self.attribute($0, kAXValueAttribute) != nil }
        }
        guard (attribute(backup, kAXValueAttribute) as? NSNumber)?.intValue == 0 else {
            throw JobError("请关闭剪映导出页的云端备份后重试。")
        }
        try click([1178,1385], in: [1280,1440])
        try require("automationcloseBtn", timeout: 120)
        guard let bytes = (try? files.attributesOfItem(atPath: output.path)[.size]) as? NSNumber,
              bytes.intValue > 100 else { throw JobError("剪映已结束导出，但找不到目标 MP4。") }
        return .mp4(output)
    }

    func finishTransitions(draft: String, caption: String, plan: DynamicTimeline) throws {
        stage = "核对待补转场的草稿"
        guard isTemplateCopy(draft), try localDraftNames().contains(draft) else {
            throw JobError("请选择由「12月11日」生成的草稿副本。")
        }
        try connectToEditor()
        if editorWindows().contains(where: { text($0).contains("TimeLineRulerAdsorb") }) {
            try key(13, flags: .maskCommand)
        }
        try openDraftCard(draft)
        try waitForEditorReady()
        try openExport(draft: draft)
        try click([1012,1385], in: [1280,1440])
        try waitForEditorReady()
        _ = try wait("已导入的循环素材") { nodes in
            nodes.first {
                let label = self.text($0)
                return (label.removingPercentEncoding ?? label).contains("循环素材-")
            }
        }
        try require("MTLSText:" + captionLine(caption))
        try checkEnd(plan.totalFrames)
        let scale = try rulerScale()
        try checkVideo(at: 366 + Double((plan.cuts.first ?? plan.totalFrames) / 2) * scale)
        try applyTransitions(plan, scale: scale)
        try saveDraft(draft, caption: caption, media: nil, plan: plan)
    }

    private func applyTransitions(_ plan: DynamicTimeline, scale: Double) throws {
        if let first = plan.cuts.first {
            let newScale = scale
            stage = "定位第一处转场接缝"
            let firstX = 366 + Double(first) * newScale
            let existing = try timelineMenu(at: [firstX,1415], expecting: [.video, .transition, .empty])
            try dismissTimelineMenu()
            if existing != .transition {
                let offset = max(5, scale * 2)
                try checkVideo(at: firstX - offset)
                try checkVideo(at: firstX + offset)
                try seek(first, scale: newScale)
                stage = "在转场面板搜索柔雅衔接"
                try searchTransition()
                try require("currentProgress|" + DynamicTimeline.timecode(first))
                stage = "在第一处接缝添加柔雅衔接"
                try click([387,406], in: [3054,1758], hover: true)
                try checkTransition(at: firstX)
            }
            stage = "将柔雅衔接应用到所有接缝"
            try click([firstX,1415], in: [3054,1758])
            if existing == .transition {
                try require("OnlineResourceInfoViewTitle:柔雅衔接", timeout: 4)
            }
            try click([2940,932], in: [3054,1758])
            try checkEnd(plan.totalFrames)
            for cut in plan.cuts {
                try checkTransition(at: 366 + Double(cut) * newScale)
            }
        }
    }

    private func saveDraft(_ draft: String, caption: String, media: URL?, plan: DynamicTimeline) throws {
        stage = "保存并重新打开草稿"
        try key(13, flags: .maskCommand)
        try require("HomePageStartProjectDesp")
        try openDraftCard(draft)
        try waitForEditorReady()
        try openExport(draft: draft)
        try click([1012,1385], in: [1280,1440])
        try waitForEditorReady()
        if let media { try confirmMedia(media) }
        try require("MTLSText:" + captionLine(caption))
        try checkEnd(plan.totalFrames)
        try checkEmpty(at: [570,1544])
        if !plan.cuts.isEmpty {
            let scale = try rulerScale()
            for cut in plan.cuts { try checkTransition(at: 366 + Double(cut) * scale) }
        }
        try click([368,1062], in: [3054,1758])
        try key(115)
        try require("currentProgress|00:00:00:00")
        let expected = Int64((plan.seconds * 1_000_000).rounded())
        _ = try wait("本地草稿时长校验") { _ in
            (try? self.localDraftEntries())?.first {
                $0.draft_name == draft && abs(($0.tm_duration ?? 0) - expected) <= 1
            }
        }
    }

    private func captionLine(_ caption: String) -> String {
        caption.components(separatedBy: .newlines).first { !$0.isEmpty } ?? caption
    }

    private func confirmMedia(_ media: URL) throws {
        let name = media.lastPathComponent.precomposedStringWithCanonicalMapping
        _ = try wait("时间线使用本次循环素材") { nodes in
            nodes.first {
                let label = self.text($0)
                return (label.removingPercentEncoding ?? label)
                    .precomposedStringWithCanonicalMapping.contains(name)
            }
        }
    }

    private func editCaption(_ caption: String) throws {
        try click([368,1062], in: [3054,1758])
        try key(115)
        try require("currentProgress|00:00:00:00")
        try click([550,1307], in: [3054,1758], count: 2)
        let field = try wait("文案编辑框") { $0.first(where: self.isCaptionField) }
        try clickElement(field)
        try key(0, flags: .maskCommand)
        try paste(caption)
        try confirmCaption(caption, step: "新文案")
        try click([1119,1152], in: [3054,1758])
        try require("MTLSText:" + captionLine(caption))
    }

    private func playhead() throws -> Int {
        try wait("时间线播放头") { nodes in
            for node in nodes {
                guard let description = self.stringAttribute(node, kAXDescriptionAttribute),
                      description.hasPrefix("currentProgress|") else { continue }
                let time = description.dropFirst("currentProgress|".count)
                    .split(separator: ":").compactMap { Int($0) }
                if time.count == 4 {
                    return (time[0] * 3600 + time[1] * 60 + time[2]) * 30 + time[3]
                }
            }
            return nil
        }
    }

    private func rulerScale() throws -> Double {
        // The playhead clamps to the draft's end. Keep every sample inside the
        // sample template's 26.2 seconds, including after one zoom-out step.
        let origin = 366.0
        var measurements: [(x: Double, frames: Double)] = []
        for x in [490.0, 626.0, 710.0, 862.0, 990.0, 1138.0, 1320.0] {
            try click([x,1062], in: [3054,1758])
            let time = Double(try playhead())
            if let previous = measurements.last, time <= previous.frames { break }
            measurements.append((x - origin, time))
        }
        guard measurements.count >= 3 else {
            throw JobError("剪映标尺可用刻度不足，无法校准。")
        }
        let estimates = measurements.map { $0.x / $0.frames }.sorted()
        let median = estimates[estimates.count / 2]
        // The timeline can snap a ruler click to a nearby cut. Fit the
        // consistent samples and discard readings affected by snapping.
        let consistent = measurements.filter { abs($0.x / median - $0.frames) < 2.5 }
        guard consistent.count >= 4 else {
            throw JobError("剪映标尺可用刻度不足，无法校准。")
        }
        let pixels = consistent.reduce(0) { $0 + $1.x * $1.frames }
        let frames = consistent.reduce(0) { $0 + $1.frames * $1.frames }
        let scale = pixels / frames
        guard (1...5).contains(scale),
              consistent.allSatisfy({ abs($0.x / scale - $0.frames) < 2.5 }) else {
            throw JobError("剪映标尺读数不一致，无法安全定位片段。")
        }
        return scale
    }

    private func seek(_ target: Int, scale: Double) throws {
        try click([366 + Double(target) * scale,1062], in: [3054,1758])
        for _ in 0..<8 {
            let current = try playhead()
            if current == target { return }
            try key(current < target ? 124 : 123)
        }
        try require("currentProgress|" + DynamicTimeline.timecode(target), timeout: 2)
    }

    private func checkEnd(_ frame: Int) throws {
        try click([368,1062], in: [3054,1758])
        try key(119)
        try require("currentProgress|" + DynamicTimeline.timecode(frame), timeout: 4)
    }

    private enum TimelineMenu: String, Hashable {
        case video = "视频"
        case audio = "音频"
        case transition = "转场"
        case empty = "空轨"

        init?(labels: Set<String>) {
            if labels.contains("替换片段") {
                self = .video
            } else if labels.contains("批量闭合空隙") && labels.contains("添加 AI 片段") {
                self = .empty
            } else if labels.contains("打开文件所在位置") && labels.contains("链接媒体") {
                self = .audio
            } else if labels.contains("输入编辑要求") && labels.contains("删除") && labels.count <= 3 {
                self = .transition
            } else {
                return nil
            }
        }
    }

    private func timelineMenu(at point: [Double], expecting expected: Set<TimelineMenu>) throws -> TimelineMenu {
        let expectedText = expected.map(\.rawValue).sorted().joined(separator: "或")
        // A Qt popup can remain open when Escape is delivered to the editor.
        // Dismiss it outside the timeline before opening another menu.
        try dismissTimelineMenu()
        try click(point, in: [3054,1758], right: true)
        var observed = Set<TimelineMenu>()
        var observedCommands = Set<String>()
        do {
            return try wait("主轨\(expectedText)右键菜单", timeout: 4) { nodes in
                for menu in nodes where self.stringAttribute(menu, kAXRoleAttribute) == kAXMenuRole {
                    let children = (self.attribute(menu, kAXChildrenAttribute) as? [AXUIElement]) ?? []
                    let labels = Set(children.flatMap { node in
                        [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute]
                            .compactMap { self.stringAttribute(node, $0) }
                            .filter { !$0.isEmpty }
                    })
                    if observedCommands.count < labels.count { observedCommands = labels }
                    if let state = TimelineMenu(labels: labels) {
                        observed.insert(state)
                        if expected.contains(state) { return state }
                    }
                }
                return nil
            }
        } catch {
            try? dismissTimelineMenu()
            let actual = observed.map(\.rawValue).sorted().joined(separator: "、")
            let commands = observedCommands.sorted().prefix(5).joined(separator: "、")
            let position = point.map { String(Int($0.rounded())) }.joined(separator: ",")
            throw JobError("坐标 \(position) 预期为\(expectedText)菜单。实际菜单：\(actual.isEmpty ? "未识别" : actual)。可读命令：\(commands.isEmpty ? "无" : commands)。")
        }
    }

    private func dismissTimelineMenu() throws {
        // The player header is outside any timeline popup, including long
        // menus that open upward over empty parts of the timeline.
        try click([1050,112], in: [3054,1758])
        _ = try wait("关闭时间线右键菜单", timeout: 3) { nodes in
            let popup = nodes.contains { node in
                guard self.stringAttribute(node, kAXRoleAttribute) == kAXMenuRole else { return false }
                let items = (self.attribute(node, kAXChildrenAttribute) as? [AXUIElement]) ?? []
                return items.contains { self.hasLabel($0, "输入编辑要求") ||
                    self.hasLabel($0, "批量闭合空隙") || self.hasLabel($0, "替换片段") }
            }
            return popup ? nil : true
        }
    }

    private func checkVideo(at x: Double) throws {
        _ = try timelineMenu(at: [x,1416], expecting: [.video])
        try dismissTimelineMenu()
    }

    private func checkEmpty(at point: [Double]) throws {
        _ = try timelineMenu(at: point, expecting: [.empty])
        try dismissTimelineMenu()
    }

    private func checkTransition(at x: Double) throws {
        _ = try timelineMenu(at: [x,1415], expecting: [.transition])
        try dismissTimelineMenu()
    }

    private func searchTransition() throws {
        let name = "柔雅衔接"
        try click([555,105], in: [3054,1758])
        try require("VETreeMainCellItem:转场效果")
        var enteredName = false
        var observedRoles = Set<String>()
        for _ in 0..<6 {
            try click([530,207], in: [3054,1758], hover: true)
            Thread.sleep(forTimeInterval: 0.24)
            let roots = [systemAccessibility, root].compactMap {
                element($0, kAXFocusedUIElementAttribute)
            }
            for focused in roots {
                let role = stringAttribute(focused, kAXRoleAttribute) ?? "无角色"
                observedRoles.insert(role)
                guard role == kAXTextFieldRole else { continue }
                var pid: pid_t = 0
                guard AXUIElementGetPid(focused, &pid) == .success,
                      NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == bundleIdentifier else {
                    continue
                }
                try ensureFront()
                if AXUIElementSetAttributeValue(focused, kAXValueAttribute as CFString, name as CFString) == .success,
                   stringAttribute(focused, kAXValueAttribute) == name {
                    enteredName = true
                    break
                }
            }
            if enteredName { break }
        }
        guard enteredName else {
            let roles = observedRoles.sorted().joined(separator: "、")
            throw JobError("剪映的转场搜索框没有收到「\(name)」。焦点控件「\(roles)」。")
        }
        try key(36)
        try require("EffectItemView:" + name, timeout: 20)
    }

    private func drag(_ from: [Double], to: [Double]) throws {
        try ensureFront()
        guard let window = window(matching: [3054,1758]) else {
            throw JobError("无法定位剪映时间线。")
        }
        let bounds = try frame(window)
        func position(_ value: [Double]) -> CGPoint {
            CGPoint(x: bounds.minX + value[0] / 2, y: bounds.minY + value[1] / 2)
        }
        let start = position(from)
        let end = position(to)
        func send(_ type: CGEventType, _ point: CGPoint) {
            CGEvent(mouseEventSource: nil, mouseType: type,
                    mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        send(.mouseMoved, start)
        Thread.sleep(forTimeInterval: 0.12)
        send(.leftMouseDown, start)
        Thread.sleep(forTimeInterval: 0.16)
        defer { send(.leftMouseUp, end) }
        for step in 1...28 {
            try ensureFront(allowRefocus: false)
            let ratio = CGFloat(step) / 28
            send(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * ratio,
                                            y: start.y + (end.y - start.y) * ratio))
            Thread.sleep(forTimeInterval: 0.017)
        }
        Thread.sleep(forTimeInterval: 0.16)
    }

    private func copyTemplate() throws -> String {
        let names = try localDraftNames()
        stage = "复制样板"
        try openDraftCard(template, showMenu: true)
        try contextCommand("复制", alongside: "重命名")
        return try wait("新草稿副本") { _ in
            (try? self.localDraftNames())?.first { self.isTemplateCopy($0) && !names.contains($0) }
        }
    }

    private func openDraftCard(_ name: String, showMenu: Bool = false) throws {
        try require("HomePageStartProjectDesp")
        // The Qt homepage summary can omit rows and does not reliably expose
        // the card titles as individual accessibility values.
        guard let index = try localDraftNames().firstIndex(of: name) else {
            throw JobError("剪映本地草稿列表中找不到「\(name)」。")
        }
        guard index < cardsPerRow * 2 else {
            throw JobError("「\(name)」在剪映首页第 \(index / cardsPerRow + 1) 行。请让它显示在本地草稿前两行。")
        }
        let column = index % cardsPerRow
        let rowY = index < cardsPerRow ? 1212.0 : 1508.0
        try click([583 + Double(column) * 232, rowY], in: [2336,1560],
                  right: showMenu, count: showMenu ? 1 : 2)
    }

    private func editorWindows() -> [AXUIElement] {
        descendants((attribute(root, kAXWindowsAttribute) as? [AXUIElement]) ?? [])
    }

    private func connectToEditor() throws {
        let candidates = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .filter { $0.bundleURL?.path.hasPrefix("/Applications/VideoFusion-macOS.app") == true }
        guard let target = candidates.first(where: {
            let process = AXUIElementCreateApplication($0.processIdentifier)
            return element(process, kAXFocusedWindowAttribute) != nil
                || (attribute(process, kAXWindowsAttribute) as? [AXUIElement])?.isEmpty == false
        }) ?? candidates.first else {
            throw JobError("请打开剪映专业版和本地草稿首页。")
        }
        for _ in 0..<22 {
            if frontmostEditor() != nil, bindWindow(marker: "TimeLineRulerAdsorb") ||
                (frontmostEditor() != nil && bindWindow(marker: "HomePageStartProjectDesp")) {
                return
            }
            activateEditor(target)
            Thread.sleep(forTimeInterval: 0.17)
        }
        let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "系统窗口"
        throw JobError("「\(stage)」时未能确认剪映编辑窗口，前台应用为「\(front)」。")
    }

    private func activateEditor(_ target: NSRunningApplication) {
        DispatchQueue.main.sync {
            NSApp.yieldActivation(to: target)
            _ = target.activate(from: .current, options: [.activateAllWindows])
        }
        let process = AXUIElementCreateApplication(target.processIdentifier)
        if let window = element(process, kAXFocusedWindowAttribute) {
            _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
    }

    private func bindWindow(marker: String) -> Bool {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            where app.bundleURL?.path.hasPrefix("/Applications/VideoFusion-macOS.app") == true {
            let process = AXUIElementCreateApplication(app.processIdentifier)
            let windows = (attribute(process, kAXWindowsAttribute) as? [AXUIElement]) ?? []
            if descendants(windows).contains(where: { text($0).contains(marker) }) {
                application = app
                root = process
                return true
            }
        }
        return false
    }

    private func frontmostEditor() -> NSRunningApplication? {
        if let focused = element(systemAccessibility, kAXFocusedApplicationAttribute) {
            var pid: pid_t = 0
            if AXUIElementGetPid(focused, &pid) == .success,
               let app = NSRunningApplication(processIdentifier: pid) {
                if app.bundleIdentifier == bundleIdentifier { return app }
            }
        }
        let app = NSWorkspace.shared.frontmostApplication
        return app?.bundleIdentifier == bundleIdentifier ? app : nil
    }

    private func openExport(draft: String) throws {
        let export = try wait("剪映编辑器导出按钮") { nodes in
            nodes.first {
                self.stringAttribute($0, kAXRoleAttribute) == kAXButtonRole &&
                    self.text($0).contains("MainWindowTitleBarExportBtn")
            }
        }
        _ = export
        try click([2980,36], in: [3054,1758])
        let expectedTitle = ("导出-" + draft).filter { !$0.isWhitespace }
        _ = try wait("确认打开的是新草稿「\(draft)」") { nodes in
            nodes.first {
                self.title($0).filter { !$0.isWhitespace } == expectedTitle
            }
        }
        try require("ExportOkBtn")
    }

    private func choose(_ path: URL, folder: Bool = false) throws {
        try require("open-panel")
        try key(5, flags: [.maskCommand, .maskShift])
        let field = try wait("前往文件夹输入框") { $0.first { self.text($0).contains("PathTextField") } }
        let result = AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, path.path as CFString)
        guard result == .success else { throw JobError("无法在剪映中输入素材路径。") }
        try key(36)
        try require("open-panel")
        if !folder {
            let item = try wait("指定素材") { nodes in
                nodes.first { self.matchesFile($0, path) }
            }
            if !isSelected(item) {
                let bounds = try frame(item)
                try mouse(CGPoint(x: bounds.midX, y: bounds.midY), right: false, count: 1)
                _ = try wait("选中指定素材") { nodes in
                    nodes.first { self.matchesFile($0, path) && self.isSelected($0) }
                }
            }
        }
        let confirm = try wait("打开所选路径") { nodes in
            nodes.first {
                self.text($0).contains("OKButton")
                    && (self.attribute($0, kAXEnabledAttribute) as? NSNumber)?.boolValue != false
            }
        }
        try activate(confirm)
    }

    private func matchesFile(_ node: AXUIElement, _ path: URL) -> Bool {
        let value = attribute(node, kAXURLAttribute)
        let url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:))
        return url?.path.precomposedStringWithCanonicalMapping == path.path.precomposedStringWithCanonicalMapping
    }

    private func isSelected(_ node: AXUIElement) -> Bool {
        (attribute(node, kAXSelectedAttribute) as? NSNumber)?.boolValue == true
    }

    private func localDraftEntries() throws -> [DraftEntry] {
        let index = files.homeDirectoryForCurrentUser.appendingPathComponent(
            "Movies/JianyingPro/User Data/Projects/com.lveditor.draft/root_meta_info.json"
        )
        guard let data = try? Data(contentsOf: index),
              let projects = try? JSONDecoder().decode(DraftIndex.self, from: data) else {
            throw JobError("读不到剪映默认位置的本地草稿列表。")
        }
        return projects.all_draft_store
            .filter { $0.draft_is_invisible != true && ($0.tm_draft_removed ?? 0) == 0 }
    }

    private func localDraftNames() throws -> [String] {
        try localDraftEntries().map(\.draft_name)
    }

    private func isTemplateCopy(_ name: String) -> Bool {
        let prefix = template + "-副本"
        guard name.hasPrefix(prefix) else { return false }
        let suffix = name.dropFirst(prefix.count)
        return suffix.isEmpty || suffix.range(of: #"^ \([0-9]+\)$"#, options: .regularExpression) != nil
    }

    private func isCaptionField(_ node: AXUIElement) -> Bool {
        let role = stringAttribute(node, kAXRoleAttribute)
        return (role == kAXTextFieldRole || role == kAXTextAreaRole) && text(node).contains("automationtextArea")
    }

    private func confirmCaption(_ caption: String, step: String) throws {
        let lineBreaks = CharacterSet(charactersIn: "\r\u{2028}\u{2029}")
        func normalized(_ text: String) -> String {
            text.replacingOccurrences(of: "\r\n", with: "\n")
                .components(separatedBy: lineBreaks).joined(separator: "\n")
                .precomposedStringWithCanonicalMapping
        }
        _ = try wait(step) { nodes in
            nodes.first {
                self.isCaptionField($0) && self.stringAttribute($0, kAXValueAttribute).map(normalized) == normalized(caption)
            }
        }
    }

    private func openImport() throws {
        let bar = try wait("文件菜单") { _ in self.element(self.root, kAXMenuBarAttribute) }
        guard let file = descendants([bar]).first(where: { title($0) == "文件" }) else {
            throw JobError("找不到剪映文件菜单。")
        }
        try activate(file)
        let item = try wait("导入") { _ in
            self.descendants([file]).first { self.text($0).contains("onFileImportMaterialTriggered:") }
        }
        try activate(item)
    }

    private func activate(_ element: AXUIElement) throws {
        try ensureFront()
        if AXUIElementPerformAction(element, kAXPressAction as CFString) == .success { return }
        try clickElement(element)
    }

    private func clickElement(_ element: AXUIElement) throws {
        let bounds = try frame(element)
        let point = CGPoint(x: bounds.midX, y: bounds.midY)
        try mouse(point, right: false, count: 1)
    }

    private func contextCommand(_ name: String, alongside companion: String? = nil, excluding excluded: String? = nil) throws {
        let node = try wait(name) { nodes in
            for menu in nodes where self.stringAttribute(menu, kAXRoleAttribute) == kAXMenuRole {
                let children = (self.attribute(menu, kAXChildrenAttribute) as? [AXUIElement]) ?? []
                if let companion, !children.contains(where: { self.hasLabel($0, companion) }) { continue }
                if let excluded, children.contains(where: { self.hasLabel($0, excluded) }) { continue }
                if let item = children.first(where: { self.hasLabel($0, name) }) { return item }
            }
            return nil as AXUIElement?
        }
        // 剪映的 Qt 右键菜单可能接受 AXPress 却不执行命令。
        try clickElement(node)
    }

    private func hasLabel(_ node: AXUIElement, _ name: String) -> Bool {
        [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].contains {
            stringAttribute(node, $0) == name
        }
    }

    private func require(_ name: String, timeout: TimeInterval = 9) throws {
        _ = try wait(name, timeout: timeout) { $0.first { self.text($0).contains(name) } }
    }

    private func waitForEditorReady() throws {
        _ = try wait("剪映时间线恢复", timeout: 15) { nodes in
            guard self.window(matching: [1448,1192]) == nil,
                  self.window(matching: [1280,1440]) == nil,
                  !nodes.contains(where: { self.text($0).contains("open-panel") }) else {
                return nil as AXUIElement?
            }
            return nodes.first { self.text($0).contains("TimeLineRulerAdsorb") }
        }
    }

    private func wait<T>(_ step: String, timeout: TimeInterval = 9, find: ([AXUIElement]) -> T?) throws -> T {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            try ensureFront()
            if step == "TimeLineRulerAdsorb" { _ = bindWindow(marker: step) }
            var windows = (attribute(root, kAXWindowsAttribute) as? [AXUIElement]) ?? []
            if let focused = element(root, kAXFocusedUIElementAttribute) {
                windows.insert(focused, at: 0)
                if let parent = element(focused, kAXParentAttribute) { windows.append(parent) }
            }
            if let result = find(descendants(windows)) { return result }
            Thread.sleep(forTimeInterval: 0.12)
        } while Date() < end
        let windows = ((attribute(root, kAXWindowsAttribute) as? [AXUIElement]) ?? [])
            .map { title($0) }.joined(separator: "、")
        throw JobError("「\(stage)」未找到「\(step)」。进程 \(application?.processIdentifier ?? 0)，窗口「\(windows)」。")
    }

    private func descendants(_ initial: [AXUIElement]) -> [AXUIElement] {
        var seen = Set<AXUIElement>()
        var result: [AXUIElement] = []
        var queue = initial
        while let element = queue.popLast(), result.count < 1800 {
            guard seen.insert(element).inserted else { continue }
            result.append(element)
            if let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] {
                queue.append(contentsOf: children.reversed())
            }
        }
        return result
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }
    private func element(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    private func title(_ node: AXUIElement) -> String {
        stringAttribute(node, kAXTitleAttribute) ?? ""
    }
    private func stringAttribute(_ node: AXUIElement, _ name: String) -> String? {
        let value = attribute(node, name)
        return (value as? String) ?? (value as? NSAttributedString)?.string
    }
    private func text(_ node: AXUIElement) -> String {
        [kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute, kAXValueAttribute, kAXURLAttribute]
            .compactMap { attribute(node, $0) }.map { String(describing: $0) }.joined(separator: " ")
    }

    private func frame(_ element: AXUIElement) throws -> CGRect {
        guard let position = attribute(element, kAXPositionAttribute),
              let size = attribute(element, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else {
            throw JobError("剪映窗口没有可用的坐标。")
        }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions), dimensions.width > 0, dimensions.height > 0 else {
            throw JobError("无法读取剪映窗口大小。")
        }
        return CGRect(origin: point, size: dimensions)
    }

    private func click(_ point: [Double], in reference: [Double], right: Bool = false, count: Int = 1, flags: CGEventFlags = [],
                       hover: Bool = false) throws {
        for _ in 0..<20 {
            try ensureFront()
            if let window = window(matching: reference), let bounds = try? frame(window) {
                let global = CGPoint(x: bounds.minX + point[0]/2, y: bounds.minY + point[1]/2)
                if hover {
                    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                            mouseCursorPosition: global, mouseButton: .left)?.post(tap: .cghidEventTap)
                    Thread.sleep(forTimeInterval: 0.18)
                }
                try mouse(global, right: right, count: count, flags: flags)
                return
            }
            Thread.sleep(forTimeInterval: 0.12)
        }
        throw JobError("「\(stage)」时剪映窗口大小与样板不同。已停止操作，请检查窗口布局。")
    }

    private func window(matching reference: [Double]) -> AXUIElement? {
        var windows = (attribute(root, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        if let focused = element(root, kAXFocusedWindowAttribute) { windows.insert(focused, at: 0) }
        return windows.first {
            guard let bounds = try? frame($0) else { return false }
            return abs(bounds.width * 2 - reference[0]) <= 80 && abs(bounds.height * 2 - reference[1]) <= 30
        }
    }

    private func ensureFront(allowRefocus: Bool = true) throws {
        var attemptedRefocus = false
        for _ in 0..<15 {
            if frontmostEditor() != nil {
                return
            }
            // Only recover from our own window taking focus. A different app
            // may have been brought to the foreground intentionally.
            if allowRefocus, !attemptedRefocus, let application,
               NSWorkspace.shared.frontmostApplication?.processIdentifier == NSRunningApplication.current.processIdentifier {
                attemptedRefocus = true
                activateEditor(application)
            }
            Thread.sleep(forTimeInterval: 0.12)
        }
        throw JobError("「\(stage)」时剪映失去前台焦点，操作已停止。")
    }

    private func mouse(_ point: CGPoint, right: Bool, count: Int, flags: CGEventFlags = []) throws {
        try ensureFront()
        let button: CGMouseButton = right ? .right : .left
        for index in 1...count {
            let down = CGEvent(mouseEventSource: nil, mouseType: right ? .rightMouseDown : .leftMouseDown,
                               mouseCursorPosition: point, mouseButton: button)
            let up = CGEvent(mouseEventSource: nil, mouseType: right ? .rightMouseUp : .leftMouseUp,
                             mouseCursorPosition: point, mouseButton: button)
            down?.setIntegerValueField(.mouseEventClickState, value: Int64(index))
            up?.setIntegerValueField(.mouseEventClickState, value: Int64(index))
            down?.flags = flags
            up?.flags = flags
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.055)
        }
    }

    private func key(_ code: CGKeyCode, flags: CGEventFlags = []) throws {
        try ensureFront()
        for down in [true,false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
        Thread.sleep(forTimeInterval: 0.20)
    }

    private func paste(_ value: String) throws {
        let board = NSPasteboard.general
        let original = board.pasteboardItems?.map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        } ?? []
        board.clearContents()
        board.setString(value, forType: .string)
        let changeCount = board.changeCount
        defer {
            if board.changeCount == changeCount {
                board.clearContents()
                let items = original.map { data in
                    let item = NSPasteboardItem()
                    for (type, bytes) in data { item.setData(bytes, forType: type) }
                    return item
                }
                if !items.isEmpty { board.writeObjects(items) }
            }
        }
        try key(9, flags: .maskCommand)
    }
}
