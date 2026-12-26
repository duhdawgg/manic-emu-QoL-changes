//
//  QoLKeepAlive.swift
//  ManicEmu
//
//  QoL build: Settings > Gameplay > Keep Game Open (on by default). iOS closes an app that sits in
//  the background (the owner saw ~20 minutes), and a widget tap then had to start the game again.
//  An app with the "audio" background mode that is playing audio keeps running, so while a game is
//  open in the background this plays silence (mixed with other apps' sound, so music keeps playing)
//  for up to an hour; the game itself stays paused. Memory that's easy to get back (image caches,
//  URL caches) is let go meanwhile, so iOS is slower to pick Manic when another app needs memory.
//
//  Audio categories: while a game runs, RetroArch uses Playback (or Ambient with Respect Silent Mode),
//  and Playback is a background category, so with the audio background mode the app could stay awake
//  on RetroArch's own (paused) audio. So whenever the app is in the background without keep-alive
//  (switch off, the hour is up, or no game), the category is Ambient, which iOS doesn't keep running;
//  the game's own category comes back when the app returns (restoreGameCategory).
//

import UIKit
import AVFoundation
import Kingfisher

enum QoLKeepAlive {
    static var isEnabled: Bool {
        Settings.defalut.getExtraBool(key: ExtraKey.keepGameOpen.rawValue) ?? true
    }

    /// How long a game is kept open in the background.
    static let limit: TimeInterval = 60 * 60

    private static var engine: AVAudioEngine? = nil
    private static var player: AVAudioPlayerNode? = nil
    private static var stopTimer: Timer? = nil
    private static var savedURLCacheMemory: Int? = nil
    private static var silence: AVAudioPCMBuffer? = nil
    private static var observers = [NSObjectProtocol]()

    static var isActive: Bool { engine != nil }

    /// The app went to the background with a game open.
    static func appEnteredBackground() {
        guard isEnabled else {
            backgroundCategoryWithoutKeepAlive()
            return
        }
        guard engine == nil else { return }
        freeMemory()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let engine = AVAudioEngine()
            let player = AVAudioPlayerNode()
            engine.attach(player)
            guard let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100) else {
                throw NSError(domain: "QoLKeepAlive", code: 1)
            }
            buffer.frameLength = 44100
            if let channels = buffer.floatChannelData {
                for channel in 0..<Int(format.channelCount) {
                    channels[channel].update(repeating: 0, count: Int(buffer.frameLength))
                }
            }
            engine.connect(player, to: engine.mainMixerNode, format: format)
            player.scheduleBuffer(buffer, at: nil, options: .loops)
            try engine.start()
            player.play()
            self.engine = engine
            self.player = player
            self.silence = buffer
            watchForStops()
            stopTimer?.invalidate()
            stopTimer = Timer.scheduledTimer(withTimeInterval: limit, repeats: false) { _ in
                note("Keep Game Open: 1 hour in the background is up, letting iOS pause the app")
                stop()
                backgroundCategoryWithoutKeepAlive()
            }
            note("Keep Game Open: on (up to 1 hour in the background)")
        } catch {
            note("Keep Game Open: couldn't start (\(error.localizedDescription))")
            stop()
            backgroundCategoryWithoutKeepAlive()
        }
    }

    /// The app went to the background with no game open (the delegate's sceneDidEnterBackground).
    static func appEnteredBackgroundWithoutGame() {
        stop()
        backgroundCategoryWithoutKeepAlive()
    }
    
    /// The app is coming back with the game screen still open.
    static func appWillEnterForeground() {
        stop()
        restoreGameCategory()
    }

    /// The game screen closed.
    static func gameClosed() {
        stop()
    }

    /// iOS stops the engine when the sound output changes (headphones or a speaker connect or
    /// disconnect) and for a phone call; without sound the app would then be suspended, so start it again.
    private static func watchForStops() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = [
            NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { notification in
                guard let changed = notification.object as? AVAudioEngine, changed === engine else { return }
                playAgain(reason: "the sound output changed")
            },
            NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { notification in
                guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
                playAgain(reason: "a call or alarm ended")
            }
        ]
    }

    private static func playAgain(reason: String) {
        guard let engine, let player, let silence else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            player.stop()
            if !engine.isRunning { try engine.start() }
            player.scheduleBuffer(silence, at: nil, options: .loops)
            player.play()
            note("Keep Game Open: \(reason), still on")
        } catch {
            note("Keep Game Open: \(reason), couldn't start again (\(error.localizedDescription))")
        }
    }

    private static func stop() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        stopTimer?.invalidate()
        stopTimer = nil
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
        silence = nil
        if let savedURLCacheMemory {
            URLCache.shared.memoryCapacity = savedURLCacheMemory
            self.savedURLCacheMemory = nil
        }
    }

    /// Ambient: a category iOS doesn't keep running in the background (other apps' sound keeps playing).
    private static func backgroundCategoryWithoutKeepAlive() {
        try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers])
    }

    /// The category RetroArch gives a running game (ui_cocoatouch.m, loadGame).
    private static func restoreGameCategory() {
        let options: AVAudioSession.CategoryOptions = [.mixWithOthers, .allowBluetoothA2DP, .allowAirPlay]
        try? AVAudioSession.sharedInstance().setCategory(Settings.defalut.respectSilentMode ? .ambient : .playback,
                                                         mode: .default, options: options)
    }

    /// Caches that come back on their own when needed.
    private static func freeMemory() {
        KingfisherManager.shared.cache.clearMemoryCache()
        if savedURLCacheMemory == nil {
            savedURLCacheMemory = URLCache.shared.memoryCapacity
        }
        URLCache.shared.memoryCapacity = 0
    }

    private static func note(_ text: String) {
        Log.debug(text)
        LibretroCore.sharedInstance().logGameNote(text)
    }
}
