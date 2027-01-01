import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if !ok { failures += 1; print("FAILED (line \(line)): \(what)") }
}

/// A game with a clip-on controller: what PlayViewController does with the guard's answers.
struct Phone {
    var tacoGuard = QoLTacoGuard()
    var isTaco = false
    var now: TimeInterval = 1000
    var held = Set<String>()
    var screenInUse = false
    
    init() { QoLTacoGuard.needsDoubleTap = false }
    mutating func connect() { tacoGuard.controllersChanged(); isTaco = true }
    mutating func disconnect() { tacoGuard.controllersChanged(); isTaco = false; held = [] }
    mutating func wait(_ seconds: TimeInterval) { now += seconds }
    mutating func down(_ button: String) {
        held.insert(button)
        if tacoGuard.pressed(button, at: now, screenInUse: screenInUse) { isTaco = true }
    }
    mutating func up(_ button: String) { held.remove(button); tacoGuard.released(button, at: now) }
    mutating func press(_ button: String = "a", for seconds: TimeInterval = 0.1) { down(button); wait(seconds); up(button) }
    mutating func play(_ presses: Int, every seconds: TimeInterval = 0.5) { for _ in 0..<presses { wait(seconds); press() } }
    mutating func tap() {
        if isTaco, tacoGuard.tapped(at: now, controllerHeld: !held.isEmpty) { isTaco = false }
    }
    mutating func doubleTap() { tap(); wait(0.25); tap() }
    mutating func touchSkin() { tacoGuard.screenUsed() }
    mutating func pill() { tacoGuard.switchedByHand(); isTaco.toggle() }
}

func playing() -> Phone { var p = Phone(); p.connect(); p.wait(2); p.play(20); return p }

@main struct TacoTest {
    static func main() {
        clippingOn(); whilePlaying(); takingOff(); mistakes(); comingBack(); byHand(); places(); taps()
        print(failures == 0 ? "OK: Taco Mode tests passed" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
    
    static func clippingOn() {
        var p = Phone()
        p.connect()
        for _ in 0..<10 { p.wait(0.8); p.tap(); check(p.isTaco, "single taps while it's being clipped on") }
        p.wait(1); p.doubleTap()
        check(!p.isTaco, "a double tap works before the first presses too")
        p = Phone(); p.connect(); p.play(4); p.wait(2); p.tap()
        check(p.isTaco, "4 presses: still a double tap")
        p = Phone(); p.connect(); p.play(5); p.wait(2); p.tap()
        check(!p.isTaco, "5 presses: one tap")
    }
    
    static func whilePlaying() {
        var p = playing()
        for delay in [0, 0.2, 0.5, 0.7] as [TimeInterval] { p.press(); p.wait(delay); p.doubleTap(); check(p.isTaco, "touched \(delay) s after a press") }
        p.press(); p.wait(0.95); p.tap(); check(p.isTaco, "touched 0.95 s after a press")
        p = playing(); p.wait(5); p.down("right"); p.wait(0.5); p.doubleTap()
        check(p.isTaco, "touched while a button is held")
        for _ in 0..<50 { p.wait(0.3); p.press("b"); p.doubleTap(); check(p.isTaco, "touched while running and jumping") }
        //a stick moved all the time
        p = playing()
        for _ in 0..<600 { p.wait(1.0 / 60); p.down("leftThumbstickUp") }
        p.doubleTap(); check(p.isTaco, "touched while a stick moves")
    }
    
    static func takingOff() {
        var p = playing(); p.wait(1.5); p.tap()
        check(!p.isTaco, "taken off: one tap is enough")
        p.wait(1); p.press("l")
        check(!p.isTaco, "one stray press while it's folded")
        for _ in 0..<40 { p.wait(0.9); p.touchSkin(); p.wait(0.9); p.press("l"); check(!p.isTaco, "stray presses while the game is played on the screen") }
        p.disconnect(); check(!p.isTaco, "turned off: regular skin")
        p.connect(); check(p.isTaco, "back on: Taco Mode")
        
        //a stray release, or one that arrives after a menu, holds nothing up
        p = playing(); p.wait(2); p.tacoGuard.released("x", at: p.now); p.tap()
        check(!p.isTaco, "release of a button that wasn't down")
        
        //it lies on one of its buttons
        p = playing(); p.wait(2); p.down("a"); p.wait(2); p.doubleTap(); check(p.isTaco, "held for 2 s: no")
        p.wait(1.5); p.tap(); check(p.isTaco, "held for 3.5 s: not one tap")
        p.wait(0.3); p.tap(); check(!p.isTaco, "held for 3.5 s: a double tap")
    }
    
    static func mistakes() {
        //a cutscene, nothing pressed for a while, something touches the glass
        var p = playing(); p.wait(20); p.tap()
        check(!p.isTaco, "flipped by mistake")
        p.wait(0.5); p.press(); check(!p.isTaco, "first press")
        p.wait(0.3); p.press("b"); check(p.isTaco, "second press: back")
        check(!QoLTacoGuard.needsDoubleTap, "not sure yet")
        p.play(4); check(!QoLTacoGuard.needsDoubleTap, "not sure yet: it may still be turning off")
        p.play(20); check(QoLTacoGuard.needsDoubleTap, "still played with: it was a mistake")
        p.wait(20); p.tap(); check(p.isTaco, "a single tap doesn't flip it again")
        p.wait(2); p.doubleTap(); check(!p.isTaco, "a double tap does")
        
        //taken off, two stray presses while it's folded, off 5 s later: that wasn't a mistake
        p = playing(); p.wait(1.5); p.tap(); p.wait(0.5); p.press(); p.wait(0.3); p.press("b")
        check(p.isTaco, "two stray presses bring it back")
        p.wait(4); p.disconnect(); check(!p.isTaco, "until it turns off")
        p.wait(60); p.connect(); p.play(30); check(!QoLTacoGuard.needsDoubleTap, "no double tap from then on")
        
        //taken off, played on the screen, clipped on again
        p = playing(); p.wait(1.5); p.tap(); p.wait(30); p.play(40)
        check(p.isTaco, "clipped on again"); check(!QoLTacoGuard.needsDoubleTap, "that's no mistake either")
        
        //two stray presses, tapped again
        p = playing(); p.wait(1.5); p.tap(); p.wait(0.3); p.press(); p.wait(0.3); p.press("b"); p.wait(1.2); p.tap()
        check(!p.isTaco, "tapped again"); p.wait(20); p.play(3); check(!QoLTacoGuard.needsDoubleTap, "meant both times")
    }
    
    static func comingBack() {
        var p = playing(); p.wait(2); p.tap(); p.wait(1)
        p.down("up"); p.wait(0.02); p.down("right"); check(!p.isTaco, "a diagonal is one press")
        p.up("up"); p.up("right"); p.wait(1)
        for _ in 0..<300 { p.wait(1.0 / 60); p.down("leftThumbstickUp") }
        check(p.isTaco, "then a stick: the second press")
        
        p = playing(); p.wait(2); p.tap()
        for _ in 0..<300 { p.wait(1.0 / 60); p.down("leftThumbstickUp") }
        check(!p.isTaco, "a stick that's held is one press")
        
        p = playing(); p.wait(2); p.tap(); p.wait(30); p.press(); p.wait(60); p.press("b")
        check(!p.isTaco, "one press now and one a minute later")
        
        //something rests on a button of the regular skin below the controller
        p = playing(); p.wait(20); p.tap(); p.screenInUse = true
        p.play(4); check(!p.isTaco, "4 presses while the screen is touched")
        p.play(1); check(p.isTaco, "5 presses in 5 s: back, whatever touches the screen")
        p = playing(); p.wait(20); p.tap(); p.screenInUse = true; p.play(20, every: 2)
        check(!p.isTaco, "now and then a press while the screen is played on")
    }
    
    static func byHand() {
        var p = playing(); p.wait(2); p.pill(); p.play(30)
        check(!p.isTaco, "the skin button: presses don't undo it")
        p.pill(); check(p.isTaco, "and on again")
        p.wait(2); p.tap(); p.pill(); p.pill(); p.play(10)
        check(!p.isTaco, "the last choice by hand counts")
    }
    
    static func places() {
        //iPhone 17 Pro, portrait; the Taco skin's lowest screen or button ends at 505
        let size = CGSize(width: 402, height: 874)
        func isIn(_ x: CGFloat, _ y: CGFloat) -> Bool { QoLTacoGuard.isCoveredPart(CGPoint(x: x, y: y), lowest: 505, size: size) }
        check(isIn(201, 700) && isIn(60, 600) && isIn(340, 820), "the covered part")
        check(!isIn(201, 300) && !isIn(201, 500), "on the skin")
        check(!isIn(201, 520) && !isIn(201, 554), "just below it")
        check(!isIn(10, 700) && !isIn(395, 700) && !isIn(201, 865), "at the edges")
        check(!QoLTacoGuard.isCoveredPart(CGPoint(x: 201, y: 860), lowest: 840, size: size), "a skin with buttons down to the bottom: nowhere")
        check(!QoLTacoGuard.isCoveredPart(.zero, lowest: 0, size: .zero), "no size yet")
    }
    
    static func taps() {
        var starts = 0, answers = [Bool](), taps = 0
        let tap = QuickTapGestureRecognizer()
        tap.canStart = { starts += 1; return $0.point.y > 555 }
        tap.onTap = { taps += 1; return answers.isEmpty ? true : answers.removeFirst() }
        let screen = Screen(tap)
        check(!tap.canPrevent(screen.other), "the other tap detectors still get theirs")
        var used = 0
        func expect(_ isUsed: Bool, _ what: String, line: Int = #line) {
            check(screen.used == used + (isUsed ? 1 : 0), what, line: line)
            check(screen.down.isEmpty && tap.state == .possible, "ready for the next one after: \(what)", line: line)
            used = screen.used
        }
        var t = screen.press(200, 700, at: 0); screen.lift(t, at: 0.08); expect(true, "a quick tap")
        t = screen.press(200, 700, at: 1); screen.move(t, 206, 705, at: 1.1); screen.lift(t, at: 1.15); expect(true, "a tap that isn't quite still")
        t = screen.press(200, 700, at: 2); screen.lift(t, at: 2.6); expect(false, "a long touch")
        t = screen.press(200, 700, at: 3); screen.move(t, 200, 660, at: 3.1); screen.move(t, 200, 700, at: 3.2); screen.lift(t, at: 3.25); expect(false, "a swipe, also when it comes back")
        t = screen.press(200, 700, at: 4); screen.lift(t, at: 4.05, cancelled: true); expect(false, "a cancelled touch")
        
        t = screen.press(200, 700, at: 5); let second = screen.press(100, 600, at: 5.05); screen.lift(t, at: 5.1); screen.lift(second, at: 5.15); expect(false, "two fingers")
        t = screen.press(200, 700, at: 5.5); let close = screen.press(206, 704, at: 5.52); screen.lift(t, at: 5.6); screen.lift(close, at: 5.6); expect(false, "two touches right next to each other")
        t = screen.press(200, 100, at: 6); let other = screen.press(200, 700, at: 6.1); screen.lift(other, at: 6.15)
        check(screen.used == used, "a tap while another finger is down"); screen.lift(t, at: 6.5); expect(false, "a tap while another finger is down")
        
        taps = 0; t = screen.press(200, 100, at: 7); check(tap.state == .failed, "a touch on the skin is let go at once")
        screen.move(t, 200, 700, at: 7.1); screen.lift(t, at: 7.15); expect(false, "a touch that starts on the skin"); check(taps == 0, "and isn't asked about")
        
        answers = [false]; t = screen.press(200, 700, at: 8); screen.lift(t, at: 8.05); expect(false, "a tap nobody wanted stays a normal touch")
        t = screen.press(200, 700, at: 8.3); screen.lift(t, at: 8.35); expect(true, "the second tap of a double tap")
    }
}
