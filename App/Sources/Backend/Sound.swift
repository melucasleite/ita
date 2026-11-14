import AVFoundation
import SwiftUI

/// Chiptune sound effects and the theme: a looping reggae sing-along with a ringing telephone.
/// Uses the ambient audio session, so the silent switch mutes it and it never
/// interrupts whatever else is playing.
@MainActor
final class Sound {
    static let shared = Sound()

    enum Effect: String, CaseIterable {
        case tap, pet, done, heart, levelup, evolve
    }

    static let musicKey = "musicOn"
    static let effectsKey = "effectsOn"

    private var effects: [Effect: AVAudioPlayer] = [:]
    private var music: AVAudioPlayer?

    private var musicOn: Bool { UserDefaults.standard.object(forKey: Self.musicKey) as? Bool ?? true }
    private var effectsOn: Bool { UserDefaults.standard.object(forKey: Self.effectsKey) as? Bool ?? true }

    private init() {
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        for effect in Effect.allCases {
            guard let url = Bundle.main.url(forResource: effect.rawValue, withExtension: "wav") else { continue }
            let player = try? AVAudioPlayer(contentsOf: url)
            player?.volume = 0.6
            player?.prepareToPlay()
            effects[effect] = player
        }
        if let url = Bundle.main.url(forResource: "farm_loop", withExtension: "wav") {
            music = try? AVAudioPlayer(contentsOf: url)
            music?.numberOfLoops = -1
            music?.volume = 0.28
        }
    }

    func play(_ effect: Effect) {
        guard effectsOn, let player = effects[effect] else { return }
        player.currentTime = 0
        player.play()
    }

    /// Start or stop the loop to match the setting and whether the app is in front.
    func updateMusic(active: Bool) {
        guard let music else { return }
        if active && musicOn {
            if !music.isPlaying { music.play() }
        } else {
            music.pause()
        }
    }
}
