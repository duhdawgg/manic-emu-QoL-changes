//
//  QoLPlayStats.swift
//  ManicEmu
//
//  QoL build: play time per game per day, so a game's info page can show this week and the
//  last 30 days next to the total. Counted by the same tick that adds to Game.totalPlayDuration
//  (PlayViewController.calculatePlayTime: 2 minutes for every 2 minutes a game is open), so the
//  numbers agree with the total. Kept in UserDefaults (QoLPlayStats: [game id: ["yyyy-MM-dd": seconds]]),
//  the last 60 days only. Counting starts with this build.
//

import Foundation

enum QoLPlayStats {
    private static let key = "QoLPlayStats"
    private static let keepDays = 60
    private static let lock = NSLock()

    private static func dayString(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private static func load() -> [String: [String: Int]] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: [String: Int]] ?? [:]
    }

    /// Adds play time to today's count of a game.
    static func add(seconds: Int, gameId: String, at date: Date = Date()) {
        guard seconds > 0, !gameId.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var all = load()
        all[gameId, default: [:]][dayString(date), default: 0] += seconds
        //days older than keepDays go (strings sort by date)
        if let oldest = Calendar.current.date(byAdding: .day, value: -keepDays, to: date) {
            let cutoff = dayString(oldest)
            for (id, days) in all {
                let kept = days.filter { $0.key >= cutoff }
                all[id] = kept.isEmpty ? nil : kept
            }
        }
        UserDefaults.standard.set(all, forKey: key)
    }

    /// Seconds played since the first day given (that day included).
    private static func seconds(gameId: String, since start: Date) -> Int {
        lock.lock()
        defer { lock.unlock() }
        let cutoff = dayString(start)
        return (load()[gameId] ?? [:]).reduce(0) { $0 + ($1.key >= cutoff ? $1.value : 0) }
    }

    /// Seconds played this week (the week as the phone's region counts it).
    static func thisWeek(gameId: String, now: Date = Date()) -> Int {
        let start = Calendar.current.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        return seconds(gameId: gameId, since: start)
    }

    /// Seconds played in the last 30 days, today included.
    static func last30Days(gameId: String, now: Date = Date()) -> Int {
        let start = Calendar.current.date(byAdding: .day, value: -29, to: now) ?? now
        return seconds(gameId: gameId, since: start)
    }

    /// "1h 20m", "45m", "0m".
    static func text(seconds: Int) -> String {
        let minutes = seconds / 60
        let hours = minutes / 60
        if hours > 0 {
            return minutes % 60 == 0 ? "\(hours)h" : "\(hours)h \(minutes % 60)m"
        }
        return "\(minutes)m"
    }

    /// The info page's line, or nil when the game hasn't been played since counting started.
    static func summary(gameId: String) -> String? {
        let month = last30Days(gameId: gameId)
        guard month > 0 else { return nil }
        return "This week \(text(seconds: thisWeek(gameId: gameId))) · Last 30 days \(text(seconds: month))"
    }
}
