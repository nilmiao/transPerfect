import AVFoundation
import Foundation
import TransCore

/// 发音：单词优先在线真人发音并按词缓存，取不到就退回系统语音合成；句子直接用系统合成。
@MainActor
final class Speaker {
    private let synth = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var generation = 0
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 3
        c.timeoutIntervalForResource = 4
        return URLSession(configuration: c)
    }()

    func stop() {
        generation += 1
        player?.stop()
        player = nil
        synth.stopSpeaking(at: .immediate)
    }

    func speak(_ text: String, accent: Accent) {
        stop()
        let gen = generation
        let t0 = Date()
        guard Pronunciation.isOnlineEligible(text), let url = Pronunciation.url(word: text, accent: accent) else {
            synthesize(text, accent: accent, reason: "not_word")
            return
        }
        let cache = Pronunciation.cacheFile(word: text, accent: accent)
        if FileManager.default.fileExists(atPath: cache.path), play(cache) {
            EventLog.shared.log("speak", ["src": "cache", "latency_ms": ms(t0)])
            return
        }
        Task {
            var data: Data?
            if let (d, resp) = try? await session.data(from: url),
               (resp as? HTTPURLResponse)?.statusCode == 200, d.count > 1000 {
                data = d
            }
            guard gen == self.generation else { return } // 期间已经换了查询或关了浮层
            if let data {
                try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: cache, options: .atomic)
                if self.play(cache) {
                    EventLog.shared.log("speak", ["src": "net", "latency_ms": self.ms(t0), "bytes": data.count])
                    return
                }
                try? FileManager.default.removeItem(at: cache) // 拿到的不是能播的音频，不留坏缓存
            }
            self.synthesize(text, accent: accent, reason: data == nil ? "net_fail" : "bad_audio")
        }
    }

    private func play(_ file: URL) -> Bool {
        guard let p = try? AVAudioPlayer(contentsOf: file), p.prepareToPlay(), p.play() else { return false }
        player = p
        return true
    }

    private func synthesize(_ text: String, accent: Accent, reason: String) {
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: accent.voiceLanguage)
        synth.speak(u)
        EventLog.shared.log("speak", ["src": "tts", "reason": reason, "voice": u.voice?.language ?? "none"])
    }

    private func ms(_ t0: Date) -> Int { Int(Date().timeIntervalSince(t0) * 1000) }
}
