import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) { if !ok { failures += 1; print("FAILED (line \(line)): \(what)") } }
/// Lets the presses on their way arrive.
func settle() { for _ in 0..<3 { ExternalInputDispatch.queue.sync {}; RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002)) } }

let manager = ExternalGameControllerManager.shared, game = LibretroCore.shared
func connect(_ controller: GCController) { NotificationCenter.default.post(name: .GCControllerDidConnect, object: controller) }
func disconnect(_ controller: GCController) { NotificationCenter.default.post(name: .GCControllerDidDisconnect, object: controller) }
func connectKeyboard() { GCKeyboard.coalesced = GCKeyboard(); NotificationCenter.default.post(name: .GCKeyboardDidConnect, object: nil) }
func disconnectKeyboard() { GCKeyboard.coalesced = nil; NotificationCenter.default.post(name: .GCKeyboardDidDisconnect, object: nil) }
func players() -> [Int?] { manager.connectedControllers.map { $0.playerIndex } }
func near(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x - b.x) < 0.001 && abs(a.y - b.y) < 0.001 }
func fresh() -> PlayViewController {
    settle()
    PlayViewController.open?.closing()
    for case let controller as MFiGameController in manager.connectedControllers { disconnect(controller.controller) }
    if GCKeyboard.coalesced != nil { disconnectKeyboard() }
    settle()
    game.pressed = [Set](repeating: [], count: 4); game.stick = [CGPoint](repeating: .zero, count: 4); game.cStick = game.stick
    ExternalInputDispatch.sink = .gameplay
    PlayViewController.open = PlayViewController()
    return PlayViewController.open!
}

let tests: [(String, () -> Void)] = [
    ("buttons and sticks", {
        let play = fresh(), taco = GCController()
        connect(taco); play.connect()
        check(players() == [0], "one controller is player 1")
        let all: [(String, LibretroButton)] = [(GCInputButtonA, .B), (GCInputButtonB, .A), (GCInputButtonX, .Y), (GCInputButtonY, .X), (GCInputLeftShoulder, .L1),
            (GCInputRightShoulder, .R1), (GCInputLeftTrigger, .L2), (GCInputRightTrigger, .R2), (GCInputButtonMenu, .start), (GCInputButtonOptions, .select)]
        for (name, button) in all {
            taco.press(name, true); settle()
            check(game.pressed[0].count == 1, "\(name) presses one button: \(game.pressed[0])")
            if ![GCInputButtonA, GCInputButtonB, GCInputButtonX, GCInputButtonY].contains(name) { check(game.pressed[0] == [button], "\(name) is \(button), not \(game.pressed[0])") }
            taco.press(name, false); settle()
            check(game.pressed[0].isEmpty, "\(name) is let go of")
        }
        taco.stick(x: 0.5, y: -0.75); settle()
        check(game.stick[0] == CGPoint(x: 0.5, y: -0.75), "the left stick: \(game.stick[0])")
        taco.stick(x: 0, y: 0); settle()
        check(game.stick[0] == .zero, "the left stick in the middle: \(game.stick[0])")
    }),
    ("a stick that goes straight to the other side", {
        // Both halves arrive in the same batch, in any order: many sticks, so that the wrong order can't hide.
        for _ in 0..<12 {
            let play = fresh(), taco = GCController()
            connect(taco); play.connect()
            for name in [GCInputLeftThumbstick, GCInputRightThumbstick] {
                let position = { name == GCInputLeftThumbstick ? game.stick[0] : game.cStick[0] }
                taco.stick(name, x: -1, y: 1); settle()
                taco.stick(name, x: 1, y: -1); settle()
                check(position() == CGPoint(x: 1, y: -1), "\(name) at the other side: \(position())")
                taco.stick(name, x: -0.5, y: 0.25); settle()
                check(position() == CGPoint(x: -0.5, y: 0.25), "\(name) back: \(position())")
                taco.stick(name, x: 0, y: 0); settle()
                check(position() == .zero, "\(name) in the middle: \(position())")
            }
        }
    }),
    ("taken off in the middle of a press", {
        for _ in 0..<60 {
            let play = fresh(), taco = GCController()
            connect(taco); play.connect()
            for _ in 0..<5 { taco.press(GCInputButtonA, true); taco.stick(x: 0.7); taco.press(GCInputButtonA, false); taco.stick(x: 0) }
            disconnect(taco)
            taco.press(GCInputButtonB, true); taco.stick(x: 1)
        }
        settle()
    }),
    ("pressed while it connects", {
        for _ in 0..<60 {
            let play = fresh(), taco = GCController()
            // iOS has the controller before the app does: presses can come as soon as the app listens.
            let hammer = Thread {
                usleep(.random(in: 0...400))
                for _ in 0..<20 { for button in taco.physicalInputProfile.buttons.values { taco.handlerQueue.async { button.pressedChangedHandler?(button, 1, true); button.pressedChangedHandler?(button, 0, false) } } }
            }
            hammer.start()
            connect(taco); play.connect()
            while !hammer.isFinished { settle() }
            settle()
            game.pressed[0] = []
            taco.press(GCInputLeftShoulder, true); settle()
            check(game.pressed[0] == [.L1], "the game gets the controller's buttons: \(game.pressed[0])")
            check(manager.connectedControllers[0].receivers.count == 2, "the app gets them too (menu, fast-forward)")
            if failures > 0 { return }
        }
    }),
    ("the same controller reported twice", {
        let play = fresh(), taco = GCController()
        connect(taco); connect(taco); play.connect()
        check(players() == [0], "it's in the list once, as player 1: \(players())")
        taco.press(GCInputLeftShoulder, true); settle()
        check(game.pressed[0] == [.L1] && game.pressed[1].isEmpty, "player 1 gets its buttons")
        disconnect(taco)
        check(players().isEmpty, "and it's gone at once")
    }),
    ("player numbers", {
        _ = fresh()
        let first = GCController(), second = GCController(), third = GCController()
        connect(first); connect(second)
        check(players() == [0, 1], "two controllers: \(players())")
        disconnect(first); connect(third)
        check(players() == [1, 0], "the free number is used again: \(players())")
        _ = fresh(); connectKeyboard(); connect(first)
        check(players() == [0, 0], "a keyboard, then a controller: both player 1: \(players())")
        _ = fresh(); connect(first); connectKeyboard(); connect(second)
        check(players() == [0, 0, 1], "a controller, a keyboard, a controller: \(players())")
        _ = fresh()
        for _ in 0..<6 { connect(GCController()) }
        check(players() == [0, 1, 2, 3, nil, nil], "iOS knows 4 players: \(players())")
        _ = fresh(); manager.forceSetPlayerIndex = 2; connect(first); connect(second)
        check(players() == [2, 2], "a number the app asked for: \(players())")
        manager.forceSetPlayerIndex = nil
    }),
    ("the game's window isn't active (yet)", {
        let play = fresh(), taco = GCController(), window = play.emulatorCore!.gameViews[0].window!.windowScene!
        connect(taco); play.connect()
        window.hasKeyboardFocus = false
        taco.press(GCInputLeftShoulder, true); settle()
        check(game.pressed[0] == [.L1], "on a phone it's the only window")
        play.controllerView.activate(AnyInput(stringValue: "start", intValue: nil, type: .controller(.controllerSkin)))
        check(game.pressed[0] == [.L1, .start], "the buttons on the screen too: \(game.pressed[0])")
        taco.press(GCInputLeftShoulder, false); settle()
        play.controllerView.deactivate(AnyInput(stringValue: "start", intValue: nil, type: .controller(.controllerSkin)))
        check(game.pressed[0].isEmpty, "let go of: \(game.pressed[0])")
        UIDevice.current.userInterfaceIdiom = .pad
        taco.press(GCInputLeftShoulder, true); settle()
        check(game.pressed[0].isEmpty, "on an iPad, buttons go to the window in use")
        taco.press(GCInputLeftShoulder, false); window.hasKeyboardFocus = true
        taco.press(GCInputRightShoulder, true); settle(); window.hasKeyboardFocus = false
        check(game.pressed[0] == [.R1], "and this is the one in use")
        taco.press(GCInputRightShoulder, false); settle()
        check(game.pressed[0].isEmpty, "a button that's let go of after the window changed doesn't stay pressed: \(game.pressed[0])")
        UIDevice.current.userInterfaceIdiom = .phone
    }),
    ("a game closes with the stick and a button held", {
        let play = fresh(), taco = GCController()
        connect(taco); play.connect()
        taco.stick(x: -1, y: 0.5); taco.press(GCInputRightShoulder, true); settle()
        play.controllerView.activate(AnyInput(stringValue: "start", intValue: nil, type: .controller(.controllerSkin)))
        check(game.pressed[0] == [.R1, .start] && game.stick[0].x == -1, "held")
        play.functionKeys = []
        play.closing()
        check(play.functionKeys.isEmpty, "closing doesn't touch fast-forward and the like: \(play.functionKeys)")
        check(game.pressed[0].isEmpty && game.stick[0] == .zero, "all let go of: \(game.pressed[0]) \(game.stick[0])")
        taco.press(GCInputRightShoulder, false); taco.stick(x: 0, y: 0); settle()
        // the next game
        let next = PlayViewController(); next.connect(); PlayViewController.open = next
        game.pressed[0] = []; game.stick[0] = .zero
        taco.stick(y: 0.8); settle()
        check(near(game.stick[0], CGPoint(x: 0, y: 0.8)), "the next game's stick only goes up: \(game.stick[0])")
    }),
    ("the menu opens with a button held", {
        let play = fresh(), taco = GCController()
        connect(taco); play.connect()
        taco.press(GCInputLeftShoulder, true); taco.stick(x: 1); settle()
        play.releaseHeldExternalCoreInputs(); ExternalInputDispatch.sink = .focusKit
        check(game.pressed[0].isEmpty && game.stick[0] == .zero, "let go of when the game pauses")
        taco.press(GCInputRightShoulder, true); taco.press(GCInputRightShoulder, false); settle()
        check(game.pressed[0].isEmpty, "presses in the menu don't reach the game")
        ExternalInputDispatch.sink = .gameplay; play.replayHeldExternalCoreInputs()
        check(game.pressed[0].isEmpty && game.stick[0].x == 1, "back in the game: the stick that's still held, no buttons")
        taco.press(GCInputLeftShoulder, false); taco.stick(x: 0); settle()
        check(game.pressed[0].isEmpty && game.stick[0] == .zero, "let go of")
    }),
]

@main struct ControllersTest {
    static func main() {
        manager.startMonitoring()
        let only = CommandLine.arguments.dropFirst().first
        for (name, test) in tests where only == nil || only == name { test(); if only == nil { print("   \(name)") } }
        print(failures == 0 ? "OK" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
