//
//  ManicWidget.swift
//  ManicWidget (QoL build)
//
//  The Home and Lock Screen widgets:
//  - Continue Playing: the last played game (Home Screen small and medium; Lock Screen circular,
//    rectangular and the line above the clock). Tap: the game starts.
//  - Recent Games: the 4 (medium) or 8 (large) most recently played games; tap one to start it.
//  The app writes what they show (QoLWidgetWriter); taps go through the game link the app already
//  handles (manicemu://launch/<game id>).
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import WidgetKit
import SwiftUI
import UIKit
import ActivityKit

@main
struct ManicWidgetBundle: WidgetBundle {
    var body: some Widget {
        ContinuePlayingWidget()
        RecentGamesWidget()
        GameActivityWidget()
    }
}

// MARK: - Timeline

struct GamesEntry: TimelineEntry {
    let date: Date
    let games: [QoLWidgetGame]
}

struct GamesProvider: TimelineProvider {
    /// Shown while the widget loads, and in the widget gallery before any game was played.
    private static let examples: [QoLWidgetGame] = [
        ("Adventure", "3DS", 60.0), ("Racing", "NDS", 3_600), ("Puzzle", "GBA", 7_200), ("Quest", "GBC", 86_400),
    ].enumerated().map { index, example in
        QoLWidgetGame(id: "example-\(index)", name: example.0, system: example.1,
                      lastPlayed: Date().addingTimeInterval(-example.2), cover: nil)
    }

    func placeholder(in context: Context) -> GamesEntry {
        GamesEntry(date: Date(), games: Self.examples)
    }

    func getSnapshot(in context: Context, completion: @escaping (GamesEntry) -> Void) {
        let games = QoLWidgetStore.load()?.games ?? []
        completion(GamesEntry(date: Date(), games: games.isEmpty && context.isPreview ? Self.examples : games))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GamesEntry>) -> Void) {
        let games = QoLWidgetStore.load()?.games ?? []
        // "Played 5 min ago" is worked out for each entry; the app asks for a reload when it changes
        // the list, so these only keep the times current.
        let now = Date()
        let offsets: [TimeInterval] = [0, 5, 15, 30, 45].map { $0 * 60 } + (1...12).map { Double($0) * 3_600 }
        let entries = offsets.map { GamesEntry(date: now.addingTimeInterval($0), games: games) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

// MARK: - Pieces

private enum Style {
    static let accent = Color(red: 0.62, green: 0.45, blue: 1.0)
    static let background = LinearGradient(colors: [Color(red: 0.13, green: 0.11, blue: 0.20),
                                                     Color(red: 0.06, green: 0.06, blue: 0.09)],
                                           startPoint: .top, endPoint: .bottom)
}

/// "Just now", "5 min ago", "2 hr ago", "yesterday"...
private func playedText(_ date: Date, at now: Date, short: Bool = false) -> String {
    if now.timeIntervalSince(date) < 60 { return "Just now" }
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = short ? .abbreviated : .short
    formatter.dateTimeStyle = .named
    return formatter.localizedString(for: date, relativeTo: now)
}

private func coverImage(_ game: QoLWidgetGame) -> UIImage? {
    guard let name = game.cover, let url = QoLWidgetStore.fileURL(name) else { return nil }
    return UIImage(contentsOfFile: url.path)
}

/// The game's cover filling its space (cropped), or a controller on a gradient.
private struct CoverFill: View {
    let game: QoLWidgetGame

    var body: some View {
        if let image = coverImage(game) {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            ZStack {
                LinearGradient(colors: [Style.accent.opacity(0.55), Color(red: 0.16, green: 0.12, blue: 0.30)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
    }
}

/// A square, rounded cover.
private struct CoverTile: View {
    let game: QoLWidgetGame
    var corner: CGFloat = 12

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay(CoverFill(game: game))
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

private struct EmptyStateView: View {
    var compact = false

    var body: some View {
        VStack(spacing: compact ? 4 : 6) {
            Image(systemName: "gamecontroller.fill")
                .font(.system(size: compact ? 24 : 30, weight: .semibold))
                .foregroundStyle(Style.accent)
            Text("No recent games")
                .font(.system(size: compact ? 13 : 15, weight: .semibold))
            Text("Play a game in Manic EMU and it shows up here.")
                .font(.system(size: compact ? 11 : 12))
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Continue Playing

struct ContinuePlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: QoLWidgetStore.continueKind, provider: GamesProvider()) { entry in
            ContinuePlayingView(entry: entry)
        }
        .configurationDisplayName("Continue Playing")
        .description("Your last played game. Tap to jump back in.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

struct ContinuePlayingView: View {
    let entry: GamesEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let game = entry.games.first
        content(game)
            .widgetURL(game.map { QoLWidgetStore.launchURL(gameID: $0.id) } ?? QoLWidgetStore.openAppURL)
    }

    @ViewBuilder
    private func content(_ game: QoLWidgetGame?) -> some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 1) {
                    Image(systemName: game == nil ? "gamecontroller.fill" : "play.fill")
                        .font(.system(size: 17, weight: .bold))
                        .widgetAccentable()
                    if let game {
                        Text(game.system)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                }
            }
            .containerBackground(for: .widget) { Color.clear }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label("Continue", systemImage: "gamecontroller.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .widgetAccentable()
                Text(game?.name ?? "No recent games")
                    .font(.system(size: 15, weight: .bold))
                    .lineLimit(1)
                if let game {
                    Text("\(game.system) · \(playedText(game.lastPlayed, at: entry.date, short: true))")
                        .font(.system(size: 12))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .containerBackground(for: .widget) { Color.clear }
        case .accessoryInline:
            Label(game?.name ?? "Manic EMU", systemImage: "gamecontroller.fill")
                .containerBackground(for: .widget) { Color.clear }
        case .systemMedium:
            if let game {
                ContinueMediumView(game: game, now: entry.date)
            } else {
                EmptyStateView().containerBackground(for: .widget) { Style.background }
            }
        default:
            if let game {
                ContinueSmallView(game: game, now: entry.date)
            } else {
                EmptyStateView(compact: true).containerBackground(for: .widget) { Style.background }
            }
        }
    }
}

private struct ContinueSmallView: View {
    let game: QoLWidgetGame
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Spacer()
                Image(systemName: "play.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Style.accent))
            }
            Spacer(minLength: 0)
            Text(game.name)
                .font(.system(size: 15, weight: .bold))
                .lineLimit(2)
            Text("\(game.system) · \(playedText(game.lastPlayed, at: now, short: true))")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
        .padding(12)
        .containerBackground(for: .widget) {
            ZStack {
                Color.black
                CoverFill(game: game)
                LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            }
        }
    }
}

private struct ContinueMediumView: View {
    let game: QoLWidgetGame
    let now: Date

    var body: some View {
        HStack(spacing: 14) {
            CoverTile(game: game, corner: 14)
            VStack(alignment: .leading, spacing: 3) {
                Text("CONTINUE PLAYING")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Style.accent)
                Text(game.name)
                    .font(.system(size: 18, weight: .bold))
                    .lineLimit(2)
                Text("\(game.system) · \(playedText(game.lastPlayed, at: now))")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Label("Play", systemImage: "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Style.accent))
            }
            .foregroundStyle(.white)
            Spacer(minLength: 0)
        }
        .padding(14)
        .containerBackground(for: .widget) {
            ZStack {
                Style.background
                CoverFill(game: game)
                    .blur(radius: 24)
                    .opacity(0.35)
            }
        }
    }
}

// MARK: - Recent Games

struct RecentGamesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: QoLWidgetStore.recentKind, provider: GamesProvider()) { entry in
            RecentGamesView(entry: entry)
        }
        .configurationDisplayName("Recent Games")
        .description("Your most recently played games. Tap one to start it.")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct RecentGamesView: View {
    let entry: GamesEntry
    @Environment(\.widgetFamily) private var family

    private let columns = 4

    var body: some View {
        let rows = family == .systemLarge ? 2 : 1
        let games = Array(entry.games.prefix(columns * rows))
        Group {
            if games.isEmpty {
                EmptyStateView()
            } else {
                VStack(alignment: .leading, spacing: family == .systemLarge ? 14 : 8) {
                    HStack(spacing: 5) {
                        Image(systemName: "gamecontroller.fill")
                            .foregroundStyle(Style.accent)
                        Text("Recent Games")
                    }
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    ForEach(0..<rows, id: \.self) { row in
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(0..<columns, id: \.self) { column in
                                let index = row * columns + column
                                if index < games.count {
                                    RecentTile(game: games[index], now: entry.date, showDetails: family == .systemLarge)
                                } else {
                                    Color.clear.frame(maxWidth: .infinity)
                                }
                            }
                        }
                    }
                    if family == .systemLarge {
                        Spacer(minLength: 0)
                    }
                }
                .padding(14)
            }
        }
        .widgetURL(QoLWidgetStore.openAppURL)
        .containerBackground(for: .widget) { Style.background }
    }
}

private struct RecentTile: View {
    let game: QoLWidgetGame
    let now: Date
    let showDetails: Bool

    var body: some View {
        Link(destination: QoLWidgetStore.launchURL(gameID: game.id)) {
            VStack(alignment: .leading, spacing: 3) {
                CoverTile(game: game, corner: 10)
                Text(game.name)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(showDetails ? 2 : 1)
                if showDetails {
                    Text("\(game.system) · \(playedText(game.lastPlayed, at: now, short: true))")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}


// MARK: - Dynamic Island and Lock Screen (Live Activity)

/// "12:34" or "1:02:03".
private func playTimeText(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds))
    let hours = total / 3_600, minutes = (total % 3_600) / 60, secs = total % 60
    return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
}

private func activityCover(_ name: String?) -> UIImage? {
    guard let name, let url = QoLWidgetStore.fileURL(name) else { return nil }
    return UIImage(contentsOfFile: url.path)
}

/// The cover, square and rounded (a controller if the game has none).
private struct ActivityCover: View {
    let cover: String?
    let size: CGFloat
    var corner: CGFloat { size * 0.22 }

    var body: some View {
        Group {
            if let image = activityCover(cover) {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Style.accent.opacity(0.45)
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: size * 0.45, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

/// This session's play time: counting up while the game runs, still while it's paused.
private struct PlayTime: View {
    let state: QoLGameActivityAttributes.ContentState

    var body: some View {
        if let since = state.since {
            Text(since.addingTimeInterval(-state.played), style: .timer)
                .monospacedDigit()
        } else {
            Text(playTimeText(state.played))
                .monospacedDigit()
        }
    }
}

private struct StatusLine: View {
    let context: ActivityViewContext<QoLGameActivityAttributes>

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: context.state.since == nil ? "pause.fill" : "play.fill")
                .font(.system(size: 10, weight: .bold))
            Text(context.state.since == nil ? "Paused" : "Playing")
            Text("·")
            PlayTime(state: context.state)
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.white.opacity(0.75))
    }
}

struct GameActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: QoLGameActivityAttributes.self) { context in
            // Lock Screen and the banner on phones without a Dynamic Island
            HStack(spacing: 12) {
                ActivityCover(cover: context.attributes.cover, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(context.attributes.name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    StatusLine(context: context)
                }
                Spacer(minLength: 0)
                Text(context.attributes.system)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Style.accent)
            }
            .padding(14)
            .activityBackgroundTint(Color(red: 0.08, green: 0.07, blue: 0.12))
            .activitySystemActionForegroundColor(.white)
            .widgetURL(QoLWidgetStore.openAppURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ActivityCover(cover: context.attributes.cover, size: 52)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(context.attributes.name)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                        StatusLine(context: context)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.attributes.system)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Style.accent)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text("Tap to go back to your game")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                }
            } compactLeading: {
                ActivityCover(cover: context.attributes.cover, size: 24)
            } compactTrailing: {
                PlayTime(state: context.state)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Style.accent)
                    .frame(maxWidth: 52)
            } minimal: {
                ActivityCover(cover: context.attributes.cover, size: 24)
            }
            .widgetURL(QoLWidgetStore.openAppURL)
            .keylineTint(Style.accent)
        }
    }
}
