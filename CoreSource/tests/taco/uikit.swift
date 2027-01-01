// Just enough of UIKit for QuickTapGestureRecognizer, and a screen that sends it touches.
import Foundation

final class UIView {}

final class UITouch: Hashable {
    var point: CGPoint
    var timestamp: TimeInterval
    init(_ point: CGPoint, _ time: TimeInterval) { self.point = point; timestamp = time }
    func location(in view: UIView?) -> CGPoint { point }
    static func == (a: UITouch, b: UITouch) -> Bool { a === b }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

final class UIEvent {
    var allTouches: Set<UITouch>?
    init(_ touches: Set<UITouch>) { allTouches = touches }
}

class UIGestureRecognizer {
    enum State { case possible, began, changed, ended, cancelled, failed }
    var state: State = .possible
    func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {}
    func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {}
    func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {}
    func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {}
    func reset() {}
    func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { true }
    func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { true }
}

/// Like UIKit: a recognizer that failed or ended gets no more touches until every finger is off the screen.
/// And at worst: another tap detector on the same view sees the end of a tap first, and cancels the ones it can.
final class Screen {
    let other = UIGestureRecognizer()
    let recognizer: UIGestureRecognizer
    private(set) var down = Set<UITouch>()
    private(set) var used = 0
    private var isDone = false
    
    init(_ recognizer: UIGestureRecognizer) { self.recognizer = recognizer }
    
    func press(_ x: CGFloat, _ y: CGFloat, at time: TimeInterval) -> UITouch {
        let touch = UITouch(CGPoint(x: x, y: y), time)
        down.insert(touch)
        send { $0.touchesBegan([touch], with: UIEvent(self.down)) }
        return touch
    }
    
    func move(_ touch: UITouch, _ x: CGFloat, _ y: CGFloat, at time: TimeInterval) {
        touch.point = CGPoint(x: x, y: y)
        touch.timestamp = time
        send { $0.touchesMoved([touch], with: UIEvent(self.down)) }
    }
    
    func lift(_ touch: UITouch, at time: TimeInterval, cancelled: Bool = false) {
        touch.timestamp = time
        if !cancelled, recognizer.canBePrevented(by: other) {
            isDone = true
        }
        send { cancelled ? $0.touchesCancelled([touch], with: UIEvent(self.down)) : $0.touchesEnded([touch], with: UIEvent(self.down)) }
        down.remove(touch)
        if down.isEmpty {
            recognizer.reset()
            recognizer.state = .possible
            isDone = false
        }
    }
    
    private func send(_ event: (UIGestureRecognizer) -> Void) {
        guard !isDone else { return }
        event(recognizer)
        if recognizer.state == .ended { used += 1 }
        isDone = recognizer.state != .possible
    }
}
