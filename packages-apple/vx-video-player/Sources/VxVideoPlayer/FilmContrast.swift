import AVFoundation
import Observation

/// Estimate the light behind the actual track. No image leaves the local player.
@MainActor @Observable
final class FilmContrast {
    private static let emptyMap = Array(repeating: false, count: 24)
    private(set) var restingInk = FilmContrast.emptyMap
    private(set) var expandedInk = FilmContrast.emptyMap
    @ObservationIgnored private var restingFraction = 0.04
    @ObservationIgnored private var expandedFraction = 0.10
    @ObservationIgnored private var sideFraction = 0.02
    @ObservationIgnored private var output: AVPlayerItemVideoOutput?
    func configure(size: CGSize, inset: CGFloat, restingInset: CGFloat) {
        sideFraction = inset / max(size.width, 1)
        restingFraction = restingInset / max(size.height, 1)
        expandedFraction = inset / max(size.height, 1)
    }

    func attach(to item: AVPlayerItem) {
        restingInk = Self.emptyMap
        expandedInk = Self.emptyMap
        let source = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        item.add(source)
        output = source
    }

    func read(_ time: CMTime) {
        guard let output, output.hasNewPixelBuffer(forItemTime: time),
            let frame = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil),
            CVPixelBufferGetPlaneCount(frame) >= 1,
            CVPixelBufferLockBaseAddress(frame, .readOnly) == kCVReturnSuccess
        else { return }
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(frame, 0) else { return }
        let width = CVPixelBufferGetWidthOfPlane(frame, 0)
        let height = CVPixelBufferGetHeightOfPlane(frame, 0)
        guard width > 0, height > 0 else { return }
        let stride = CVPixelBufferGetBytesPerRowOfPlane(frame, 0)
        // Sample both positions from one frame so a paused video can lift the track immediately.
        func rows(at fraction: CGFloat) -> [Int] {
            let y = min(height - 1, max(0, Int(Double(height) * (1 - fraction))))
            return [max(0, y - 2), y, min(height - 1, y + 2)]
        }
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        let edge = min(0.15, max(0, sideFraction))
        let restingRows = rows(at: restingFraction)
        let expandedRows = rows(at: expandedFraction)
        var resting = restingInk
        var expanded = expandedInk
        for i in resting.indices {
            var restingSum = 0, expandedSum = 0
            for j in 0..<8 {
                let u = (Double(i) + (Double(j) + 0.5) / 8.0) / Double(resting.count)
                let x = min(width - 1, Int(Double(width) * (edge + u * (1 - 2 * edge))))
                for row in restingRows { restingSum += Int(pixels[row * stride + x]) }
                for row in expandedRows { expandedSum += Int(pixels[row * stride + x]) }
            }
            // vx-bot/NOTE: Two thresholds prevent flicker over mid-grey frames in video-range luma.
            resting[i] = restingSum > 24 * (resting[i] ? 130 : 148)
            expanded[i] = expandedSum > 24 * (expanded[i] ? 130 : 148)
        }
        if resting != restingInk { restingInk = resting }
        if expanded != expandedInk { expandedInk = expanded }
    }
}
