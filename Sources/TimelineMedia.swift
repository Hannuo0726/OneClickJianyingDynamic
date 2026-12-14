import AVFoundation

nonisolated private func frames(_ count: Int) -> CMTime {
    CMTime(value: Int64(count), timescale: 30)
}

enum TimelineMedia {
    static func plan(for url: URL) async throws -> DynamicTimeline {
        let (_, track) = try await videoSource(url)
        return try await DynamicTimeline(duration: track.load(.timeRange).duration)
    }

    private static func videoSource(_ url: URL) async throws -> (AVURLAsset, AVAssetTrack) {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw JobError("所选文件没有可用的视频轨道。")
        }
        return (asset, track)
    }

    static func prepare(_ url: URL, plan: DynamicTimeline, in folder: URL) async throws -> URL {
        let (asset, source) = try await videoSource(url)
        let sourceRange = try await source.load(.timeRange)
        let naturalSize = try await source.load(.naturalSize)
        let orientation = try await source.load(.preferredTransform)
        let bounds = CGRect(origin: .zero, size: naturalSize).applying(orientation)
        guard bounds.width >= 2, bounds.height >= 2,
              bounds.width.isFinite, bounds.height.isFinite else {
            throw JobError("读不到视频的画面尺寸。")
        }
        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(withMediaType: .video,
                                                            preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw JobError("无法创建循环视频轨道。")
        }
        let sourceAudio = try await asset.loadTracks(withMediaType: .audio).first
        let audioSourceRange = try await sourceAudio?.load(.timeRange)
        let audioTrack = sourceAudio.flatMap { _ in
            composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        }
        videoTrack.preferredTransform = orientation
        for start in stride(from: 0, to: plan.totalFrames, by: plan.sourceFrames) {
            let length = min(plan.sourceFrames, plan.totalFrames - start)
            let requested = CMTimeRange(start: sourceRange.start, duration: frames(length))
            let actual = requested.intersection(sourceRange)
            try videoTrack.insertTimeRange(actual, of: source, at: frames(start))
            if actual.duration < requested.duration {
                videoTrack.scaleTimeRange(CMTimeRange(start: frames(start), duration: actual.duration),
                                          toDuration: requested.duration)
            }
            if let sourceAudio, let audioSourceRange, let audioTrack {
                let audioRange = requested.intersection(audioSourceRange)
                if audioRange.isValid, !audioRange.isEmpty {
                    try audioTrack.insertTimeRange(
                        audioRange, of: sourceAudio,
                        at: frames(start) + (audioRange.start - sourceRange.start)
                    )
                }
            }
        }
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent("循环素材-" + folder.lastPathComponent.prefix(8) + ".mov")
        do {
            guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
                throw JobError("无法准备循环素材。")
            }
            exporter.timeRange = CMTimeRange(start: .zero, duration: frames(plan.totalFrames))
            exporter.outputURL = destination
            exporter.outputFileType = .mov
            await exporter.export()
            guard exporter.status == .completed else {
                throw exporter.error ?? JobError("生成循环素材失败。")
            }
            let written = try await AVURLAsset(url: destination).loadTracks(withMediaType: .video)
            guard let duration = try await written.first?.load(.timeRange).duration,
                  duration.convertScale(30, method: .roundHalfAwayFromZero).value == plan.totalFrames else {
                throw JobError("循环素材的画面时长与计划不符。")
            }
            return destination
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
    }
}
