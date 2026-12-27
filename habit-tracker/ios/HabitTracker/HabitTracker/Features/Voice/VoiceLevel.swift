// [review:need-review] PHASE-03/329
// summary: loudness of the microphone as 0...1 — measured from an audio buffer, smoothed by a meter of its own so only the bars redraw, and drawn as lime bars that stand still under Reduce Motion
import Accelerate
import AVFoundation
import SwiftUI

enum VoiceLevel {
    /// Decibels of full scale: quieter than the first is silence, louder than the second fills the bars.
    private static let quietest = -50.0
    private static let loudest = -12.0

    static func level(rms: Double) -> Double {
        guard rms > 0 else { return 0 }
        let decibels = 20 * log10(rms)
        return min(max((decibels - quietest) / (loudest - quietest), 0), 1)
    }

    static func level(of buffer: AVAudioPCMBuffer) -> Double {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(buffer.frameLength))
        return level(rms: Double(rms))
    }
}

/// The level on screen. It rises at once and falls slowly, so speech reads as movement and not as flicker.
@MainActor
final class VoiceMeter: ObservableObject {
    /// Share of the old level that is left after one quieter buffer.
    private static let fall = 0.7

    @Published private(set) var level = 0.0

    func take(_ heard: Double) {
        level = max(heard, level * Self.fall)
    }

    func reset() {
        level = 0
    }
}

/// Lime bars that follow the voice: they move only when the phone hears something.
struct VoiceLevelBars: View {
    @ObservedObject var meter: VoiceMeter
    var height: CGFloat = 24
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let shape = [0.45, 0.75, 1, 0.75, 0.45]
    /// A silent bar is still a dot, so the row does not vanish between words.
    private static let dot = 0.16
    /// Where the bars stand under Reduce Motion.
    static let stillLevel = 0.5
    private static let barWidth: CGFloat = 3

    static func fractions(level: Double) -> [Double] {
        shape.map { dot + (1 - dot) * min(max(level, 0), 1) * $0 }
    }

    var body: some View {
        HStack(spacing: Self.barWidth) {
            ForEach(Array(Self.fractions(level: reduceMotion ? Self.stillLevel : meter.level).enumerated()), id: \.offset) { _, fraction in
                Capsule()
                    .fill(DS.Palette.lime)
                    .frame(width: Self.barWidth, height: height * fraction)
            }
        }
        .frame(height: height)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: meter.level)
        .accessibilityHidden(true)
    }
}
