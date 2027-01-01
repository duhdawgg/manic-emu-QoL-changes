// Stand-ins for what the controller code uses of iOS and the rest of the app, good enough to run it on Linux.
import Foundation

// MARK: UIKit, Objective-C
open class UIResponder: NSObject {}
public enum UIUserInterfaceIdiom { case phone, pad }
public class UIDevice { static let current = UIDevice(); var userInterfaceIdiom = UIUserInterfaceIdiom.phone }
class UIWindowScene { var hasKeyboardFocus = true }
class UIWindow { var windowScene: UIWindowScene? = UIWindowScene() }
class GameView { var window: UIWindow? = UIWindow() }
/// The app's own button maps (System.core).
struct SystemFiles { func url(forResource name: String, withExtension type: String) -> URL? { URL(fileURLWithPath: ProcessInfo.processInfo.environment["SYSTEM_CORE"]! + "/\(name).\(type)") } }
extension Bundle { static var resources: SystemFiles { SystemFiles() } }

enum objc_AssociationPolicy { case OBJC_ASSOCIATION_RETAIN_NONATOMIC }
private final class Associated { weak var owner: AnyObject?; let value: Any?; init(_ owner: AnyObject, _ value: Any?) { self.owner = owner; self.value = value } }
private var associated = [ObjectIdentifier: Associated]()
private let associatedLock = NSLock()
func objc_getAssociatedObject(_ object: Any, _ key: UnsafeRawPointer) -> Any? {
    associatedLock.lock(); defer { associatedLock.unlock() }
    if let found = associated[ObjectIdentifier(object as AnyObject)], found.owner === (object as AnyObject) { return found.value }
    associatedLock.unlock(); usleep(.random(in: 0...400)); associatedLock.lock() // (another thread can get here too)
    return nil
}
func objc_setAssociatedObject(_ object: Any, _ key: UnsafeRawPointer, _ value: Any?, _ policy: objc_AssociationPolicy) {
    associatedLock.lock(); defer { associatedLock.unlock() }
    associated[ObjectIdentifier(object as AnyObject)] = Associated(object as AnyObject, value)
}

final class NSMapTable<K: AnyObject, V: AnyObject> {
    private final class Entry { weak var key: AnyObject?; let value: AnyObject?; init(_ key: AnyObject, _ value: AnyObject?) { self.key = key; self.value = value } }
    private var entries = [Entry]()
    static func weakToStrongObjects() -> NSMapTable { NSMapTable() }
    struct Keys { let allObjects: [Any] }
    func keyEnumerator() -> Keys { Keys(allObjects: entries.compactMap { $0.key }) }
    func object(forKey key: AnyObject) -> AnyObject? { entries.first { $0.key === key }?.value }
    func removeObject(forKey key: AnyObject) { entries.removeAll { $0.key === key || $0.key == nil } }
    func setObject(_ value: AnyObject?, forKey key: AnyObject) { removeObject(forKey: key); entries.append(Entry(key, value)) }
}
final class NSHashTable<T: AnyObject> {
    private final class Entry { weak var object: T?; init(_ object: T) { self.object = object } }
    private var entries = [Entry]()
    static func weakObjects() -> NSHashTable { NSHashTable() }
    func add(_ object: T) { if !entries.contains(where: { $0.object === object }) { entries.append(Entry(object)) } }
}

// MARK: GameController
public enum GCControllerPlayerIndex { case indexUnset, index1, index2, index3, index4 }
public class GCControllerElement: NSObject {
    enum SystemGestureState { case enabled, alwaysReceive, disabled }
    var preferredSystemGestureState = SystemGestureState.enabled
}
public class GCControllerButtonInput: GCControllerElement {
    var pressedChangedHandler: ((GCControllerButtonInput, Float, Bool) -> Void)?
}
public class GCControllerAxisInput: GCControllerElement { var valueChangedHandler: ((GCControllerAxisInput, Float) -> Void)? }
public class GCControllerDirectionPad: GCControllerElement {
    let xAxis = GCControllerAxisInput(), yAxis = GCControllerAxisInput()
    let up = GCControllerButtonInput(), down = GCControllerButtonInput(), left = GCControllerButtonInput(), right = GCControllerButtonInput()
}
public class GCPhysicalInputProfile: NSObject { var buttons = [String: GCControllerButtonInput](), dpads = [String: GCControllerDirectionPad]() }
let GCInputButtonA = "Button A", GCInputButtonB = "Button B", GCInputButtonX = "Button X", GCInputButtonY = "Button Y"
let GCInputLeftShoulder = "Left Shoulder", GCInputRightShoulder = "Right Shoulder", GCInputLeftTrigger = "Left Trigger", GCInputRightTrigger = "Right Trigger"
let GCInputLeftThumbstickButton = "Left Thumbstick Button", GCInputRightThumbstickButton = "Right Thumbstick Button"
let GCInputButtonMenu = "Button Menu", GCInputButtonOptions = "Button Options", GCInputButtonHome = "Button Home"
let GCInputDirectionPad = "Direction Pad", GCInputLeftThumbstick = "Left Thumbstick", GCInputRightThumbstick = "Right Thumbstick"
public class GCController: NSObject {
    static var all = [GCController]()
    static func controllers() -> [GCController] { all }
    static func startWirelessControllerDiscovery(completionHandler: (() -> Void)?) {}
    static func stopWirelessControllerDiscovery() {}
    var vendorName: String? = "DUALSHOCK 4 Wireless Controller", productCategory = "DualShock 4"
    var playerIndex = GCControllerPlayerIndex.indexUnset
    var handlerQueue = DispatchQueue.main
    let physicalInputProfile = GCPhysicalInputProfile()
    override init() {
        for name in [GCInputButtonA, GCInputButtonB, GCInputButtonX, GCInputButtonY, GCInputLeftShoulder, GCInputRightShoulder, GCInputLeftTrigger,
                     GCInputRightTrigger, GCInputLeftThumbstickButton, GCInputRightThumbstickButton, GCInputButtonMenu, GCInputButtonOptions, GCInputButtonHome] {
            physicalInputProfile.buttons[name] = GCControllerButtonInput()
        }
        for name in [GCInputDirectionPad, GCInputLeftThumbstick, GCInputRightThumbstick] { physicalInputProfile.dpads[name] = GCControllerDirectionPad() }
    }
    // What the person holding it does; iOS reports it on the handler queue.
    func press(_ name: String, _ pressed: Bool) {
        let button = physicalInputProfile.buttons[name]!
        handlerQueue.async { button.pressedChangedHandler?(button, pressed ? 1 : 0, pressed) }
    }
    func stick(_ name: String = GCInputLeftThumbstick, x: Float? = nil, y: Float? = nil) {
        let stick = physicalInputProfile.dpads[name]!
        handlerQueue.async {
            if let x { stick.xAxis.valueChangedHandler?(stick.xAxis, x) }
            if let y { stick.yAxis.valueChangedHandler?(stick.yAxis, y) }
        }
    }
}
public class GCKeyboardInput: NSObject { var keyChangedHandler: ((GCKeyboardInput, GCControllerButtonInput, GCKeyCode, Bool) -> Void)? }
public class GCKeyboard: NSObject { static var coalesced: GCKeyboard?; var keyboardInput: GCKeyboardInput? = GCKeyboardInput() }
extension Notification.Name {
    static let GCControllerDidConnect = Notification.Name("GCControllerDidConnectNotification"), GCControllerDidDisconnect = Notification.Name("GCControllerDidDisconnectNotification")
    static let GCKeyboardDidConnect = Notification.Name("GCKeyboardDidConnectNotification"), GCKeyboardDidDisconnect = Notification.Name("GCKeyboardDidDisconnectNotification")
}

// MARK: the app
public extension GameControllerInputType { static let controllerSkin = GameControllerInputType("controllerSkin") }
public extension GameType { static let _3ds = GameType("public.aoshuang.game.3ds") }
func == <T: RawRepresentable>(lhs: Int, rhs: T) -> Bool where T.RawValue == Int { lhs == rhs.rawValue }
struct TestCore {
    let name = "3DS", gameInputType: any Input.Type = ThreeDSGameInput.self, resourceBundle = SystemFiles()
    var emulatorBridge: AzaharEmulatorBridge { AzaharEmulatorBridge.shared }
}
enum Delta { static func core(for type: GameType) -> TestCore? { type == ._3ds ? TestCore() : nil } }
class EmulatorBridgeBase: NSObject {
    func activateInput(_ input: Int, value: Double, playerIndex: Int) {}
    func deactivateInput(_ input: Int, playerIndex: Int) {}
}
enum LibretroButton { case A, B, X, Y, L1, L2, R1, R2, start, select, up, down, left, right }
/// The emulator's side: what the game sees (players 1 to 4).
class LibretroCore {
    static let shared = LibretroCore()
    static func sharedInstance() -> LibretroCore { shared }
    var pressed = [Set<LibretroButton>](repeating: [], count: 4), stick = [CGPoint](repeating: .zero, count: 4), cStick = [CGPoint](repeating: .zero, count: 4)
    func press(_ button: LibretroButton, playerIndex: UInt32) { precondition(Thread.isMainThread); pressed[Int(playerIndex)].insert(button) }
    func release(_ button: LibretroButton, playerIndex: UInt32) { precondition(Thread.isMainThread); pressed[Int(playerIndex)].remove(button) }
    func moveStick(_ isLeft: Bool, x: CGFloat, y: CGFloat, playerIndex: UInt32) {
        precondition(Thread.isMainThread)
        if isLeft { stick[Int(playerIndex)] = CGPoint(x: x, y: y) } else { cStick[Int(playerIndex)] = CGPoint(x: x, y: y) }
    }
    func sendTouchEventX(_ x: CGFloat, y: CGFloat) {}
    func releaseTouchEvent() {}
}
class EmulatorCore: NSObject {
    let deltaCore = TestCore(), gameType = GameType._3ds
    var gameViews = [GameView()]
    var gameControllers = NSHashTable<AnyObject>.weakObjects()
    let reactivateInputsQueue = DispatchQueue(label: "reactivate")
    var reactivateInputsDispatchGroup: DispatchGroup?
}
/// The screen's controls: presses come on the main thread.
final class Skin: NSObject, GameController {
    final class Mapping: GameControllerInputMappingProtocol {
        let gameControllerInputType = GameControllerInputType.controllerSkin
        func input(forControllerInput input: any Input) -> (any Input)? { ThreeDSGameInput(stringValue: input.stringValue) }
    }
    let name = "Skin", inputType = GameControllerInputType.controllerSkin, defaultInputMapping: (any GameControllerInputMappingProtocol)? = Mapping()
    var playerIndex: Int? = 0
}
class PlayViewController: NSObject, GameControllerReceiver {
    let emulatorCore: EmulatorCore? = EmulatorCore(), controllerView = Skin()
    var functionKeys = [String]()
    static var open: PlayViewController?
    override init() { super.init(); controllerView.addReceiver(self); controllerView.addReceiver(emulatorCore!) }
    func connect() { for controller in ExternalGameControllerManager.shared.connectedControllers { controller.addReceiver(self); controller.addReceiver(emulatorCore!) } }
    func gameController(_ gameController: any GameController, didActivate input: any Input, value: Double) { functionKeys.append("+" + input.stringValue) }
    func gameController(_ gameController: any GameController, didDeactivate input: any Input) { functionKeys.append("-" + input.stringValue) }
}
