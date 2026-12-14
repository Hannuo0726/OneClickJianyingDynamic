import AVFoundation

struct DynamicTimeline {
    static let fps = 30
    static let minimum = 25 * fps
    static let maximum = 30 * fps
    static let target = 27 * fps

    let totalFrames: Int
    let sourceFrames: Int
    let cuts: [Int]

    var seconds: Double { Double(totalFrames) / Double(Self.fps) }
    var transitionSeconds: Double {
        let boundaries = [0] + cuts + [totalFrames]
        let shortest = zip(boundaries.dropFirst(), boundaries).map(-).min() ?? totalFrames
        return min(1, max(0.1, floor(Double(shortest) / 9) / 10))
    }

    init(duration: CMTime) throws {
        guard duration.isNumeric, duration.seconds > 0 else {
            throw JobError("读不到有效的视频时长。")
        }
        let possible = CMTimeMinimum(duration, CMTime(value: 901, timescale: 30))
        sourceFrames = max(1, Int(possible.convertScale(30, method: .roundTowardZero).value))
        if duration.seconds > 30 {
            totalFrames = Self.target
        } else if sourceFrames >= Self.minimum {
            totalFrames = sourceFrames
        } else {
            let lower = (Self.minimum + sourceFrames - 1) / sourceFrames
            let upper = Self.maximum / sourceFrames
            if lower <= upper {
                let preferred = Int((Double(Self.target) / Double(sourceFrames)).rounded())
                totalFrames = min(upper, max(lower, preferred)) * sourceFrames
            } else {
                totalFrames = Self.target
            }
        }

        // Group very short repeats so the editor can attach a transition to a usable cut.
        let group = (15 + sourceFrames - 1) / sourceFrames
        let section = group * sourceFrames
        cuts = stride(from: section, through: max(0, totalFrames - 9), by: section).map { $0 }
    }

    static func timecode(_ frames: Int) -> String {
        String(format: "%02d:%02d:%02d:%02d", frames / 108000, frames / 1800 % 60,
               frames / 30 % 60, frames % 30)
    }
}
