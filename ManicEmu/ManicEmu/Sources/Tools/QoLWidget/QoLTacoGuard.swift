//
//  QoLTacoGuard.swift
//  ManicEmu
//
//  QoL build, Taco Mode: decides when a tap on the screen or a press on the controller may switch the skin,
//  so that it doesn't flip by accident. PlayViewController ("Taco Mode") tells it what happens.
//  Foundation only, so CoreSource/tests/taco/run.sh can compile and test it on Linux.
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A clip-on controller stays connected for some seconds after it's taken off (the Pocket Taco turns off 5 seconds
/// after it's closed). A tap on the part of the screen it covered brings the regular skin back before that, and
/// playing with the controller again brings Taco Mode back. All times are seconds on the same running clock.
struct QoLTacoGuard {
    // MARK: What counts as a tap
    
    /// Longer is a grip, or the controller leaning on the glass.
    static let longestTap: TimeInterval = 0.4
    /// In points. Further is a swipe.
    static let furthestTap: CGFloat = 12
    /// A finger that just misses the skin's lowest button must not count: this far below it, the controller covers the glass.
    static let gapBelowSkin: CGFloat = 50
    /// The hand that holds the phone reaches around its edges.
    static let gapAtEdges: CGFloat = 24
    
    /// The part of the screen only a taken-off controller uncovers. lowest: where the skin's lowest button or screen ends.
    static func isCoveredPart(_ point: CGPoint, lowest: CGFloat, size: CGSize) -> Bool {
        point.y >= lowest + gapBelowSkin && point.y <= size.height - gapAtEdges
            && point.x >= gapAtEdges && point.x <= size.width - gapAtEdges
    }
    
    static func isTap(from start: CGPoint, to end: CGPoint, duration: TimeInterval) -> Bool {
        duration <= longestTap && isStill(from: start, to: end)
    }
    
    static func isStill(from start: CGPoint, to end: CGPoint) -> Bool {
        let x = end.x - start.x, y = end.y - start.y
        return x * x + y * y <= furthestTap * furthestTap
    }
    
    // MARK: When a tap or a press counts
    
    /// After a press or release on the controller: pressing it can push it against the glass.
    static let quietTime: TimeInterval = 1
    /// The same while a button is held. Longer than that without another press, it may lie on that button somewhere.
    static let quietTimeHeld: TimeInterval = 3
    static let doubleTapTime: TimeInterval = 0.6
    /// Before this many presses the controller may still be on its way onto the phone: a double tap then.
    static let pressesInUse = 5
    /// A diagonal on the D-pad comes as two presses at once.
    static let samePressTime: TimeInterval = 0.1
    /// Putting the controller away can press a button: one isn't playing, two in a row are.
    static let pressesToComeBack = 2
    /// So many are, even while something touches the skin's buttons.
    static let pressesForSure = 5
    /// Both within this time.
    static let pressesTime: TimeInterval = 5
    /// Played on within this time after a tap, and still this long after it: the tap was a mistake.
    static let mistakeWithin: TimeInterval = 3
    static let mistakeSureAfter: TimeInterval = 8
    
    /// A tap was a mistake before: from then on it takes a double tap, until the app is closed.
    static var needsDoubleTap = false
    
    private var held = Set<String>()
    private var lastInput = -TimeInterval.infinity
    private var lastPress = -TimeInterval.infinity
    private var presses = 0
    private var lastTap = -TimeInterval.infinity
    /// When a tap brought the regular skin back; nil once Taco Mode is back, or the skin was picked by hand.
    private var leftAt: TimeInterval?
    /// Presses since then: in a row (no touch on the skin's buttons in between), and the times of the last ones.
    private var pressesInARow = 0
    private var recentPresses = [TimeInterval]()
    private var possibleMistake: TimeInterval?
    
    /// A quick tap on the covered part, while Taco Mode shows. True: back to the regular skin.
    mutating func tapped(at now: TimeInterval, controllerHeld: Bool) -> Bool {
        guard now - lastInput >= (controllerHeld ? Self.quietTimeHeld : Self.quietTime) else { return false }
        let isDoubleTap = now - lastTap <= Self.doubleTapTime
        lastTap = now
        let isOneEnough = presses >= Self.pressesInUse && !controllerHeld && !Self.needsDoubleTap
        guard isDoubleTap || isOneEnough else { return false }
        stopWatching()
        leftAt = now
        return true
    }
    
    /// A controller button is down. screenInUse: a finger is on the skin's buttons. True: Taco Mode is wanted again.
    mutating func pressed(_ input: String, at now: TimeInterval, screenInUse: Bool) -> Bool {
        lastInput = now
        //a stick reports all the time
        guard held.insert(input).inserted, now - lastPress > Self.samePressTime else { return false }
        lastPress = now
        presses += 1
        if let mistake = possibleMistake, now - mistake > Self.mistakeSureAfter {
            possibleMistake = nil
            Self.needsDoubleTap = true
        }
        guard let left = leftAt else { return false }
        recentPresses.removeAll(where: { now - $0 > Self.pressesTime })
        if screenInUse {
            pressesInARow = 0
        } else {
            pressesInARow = recentPresses.isEmpty ? 1 : pressesInARow + 1
        }
        recentPresses.append(now)
        guard pressesInARow >= Self.pressesToComeBack || recentPresses.count >= Self.pressesForSure else { return false }
        let wasMistake = recentPresses[0] - left <= Self.mistakeWithin
        stopWatching()
        possibleMistake = wasMistake ? left : nil
        return true
    }
    
    mutating func released(_ input: String, at now: TimeInterval) {
        guard held.remove(input) != nil else { return }
        lastInput = now
    }
    
    /// A button of the skin was touched: the game is played on the screen.
    mutating func screenUsed() {
        pressesInARow = 0
    }
    
    /// The skin was switched another way (the skin button, Hide Controls): that stays as it is.
    mutating func switchedByHand() {
        stopWatching()
    }
    
    /// A controller connected, or the last one is gone.
    mutating func controllersChanged() {
        self = QoLTacoGuard()
    }
    
    private mutating func stopWatching() {
        lastTap = -TimeInterval.infinity
        leftAt = nil
        pressesInARow = 0
        recentPresses = []
        possibleMistake = nil
    }
}
