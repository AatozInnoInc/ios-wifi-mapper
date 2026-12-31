import AVFoundation
#if os(iOS)
import UIKit
#endif

/// The meter's click, with a tap you can feel on iPhone. Plays alongside other audio, and iPhone's silent switch mutes it.
@MainActor
final class Clicker {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var click: AVAudioPCMBuffer?
    #if os(iOS)
    private let haptics = UIImpactFeedbackGenerator(style: .light)
    #endif

    func click(closeness: Double, sound: Bool) {
        #if os(iOS)
        haptics.impactOccurred(intensity: 0.4 + 0.6 * closeness)
        #endif
        guard sound, start(), let click else { return }
        player.scheduleBuffer(click)
    }

    func stop() {
        player.stop()
        engine.stop()
    }

    /// Also picks up again after a call or a change of headphones has stopped the engine.
    private func start() -> Bool {
        if engine.isRunning { return true }
        if click == nil {
            guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else { return false }
            click = Self.makeClick(format)
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
        }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
        #endif
        guard (try? engine.start()) != nil else { return false }
        player.play()
        return true
    }

    /// 15 ms of a fading 1.8 kHz tone.
    private static func makeClick(_ format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let frames = Int(format.sampleRate * 0.015)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let out = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        for i in 0..<frames {
            let t = Double(i) / format.sampleRate
            out[i] = Float(0.5 * sin(2 * .pi * 1800 * t) * exp(-t * 300))
        }
        return buffer
    }
}
