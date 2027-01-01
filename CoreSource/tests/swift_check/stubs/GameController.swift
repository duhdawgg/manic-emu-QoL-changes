// What the app uses of GameController, as Apple's documentation declares it.
@_exported import Foundation
@_exported import UIKit
public typealias GCControllerButtonValueChangedHandler = (GCControllerButtonInput, Float, Bool) -> Void
public typealias GCControllerAxisValueChangedHandler = (GCControllerAxisInput, Float) -> Void
public typealias GCControllerDirectionPadValueChangedHandler = (GCControllerDirectionPad, Float, Float) -> Void
public typealias GCKeyboardValueChangedHandler = (GCKeyboardInput, GCControllerButtonInput, GCKeyCode, Bool) -> Void
open class GCControllerElement: NSObject {
    public enum SystemGestureState: Int { case enabled, alwaysReceive, disabled }
    open var preferredSystemGestureState = SystemGestureState.enabled
    open var isBoundToSystemGesture: Bool { false }
    open var sfSymbolsName: String?
    open var localizedName: String?
}
open class GCControllerButtonInput: GCControllerElement {
    open var valueChangedHandler: GCControllerButtonValueChangedHandler?
    open var pressedChangedHandler: GCControllerButtonValueChangedHandler?
    open var value: Float { 0 }
    open var isPressed: Bool { false }
}
open class GCControllerAxisInput: GCControllerElement {
    open var valueChangedHandler: GCControllerAxisValueChangedHandler?
    open var value: Float { 0 }
}
open class GCControllerDirectionPad: GCControllerElement {
    open var valueChangedHandler: GCControllerDirectionPadValueChangedHandler?
    open var xAxis: GCControllerAxisInput { .init() }
    open var yAxis: GCControllerAxisInput { .init() }
    open var up: GCControllerButtonInput { .init() }
    open var down: GCControllerButtonInput { .init() }
    open var left: GCControllerButtonInput { .init() }
    open var right: GCControllerButtonInput { .init() }
}
public protocol GCDevice: NSObjectProtocol {
    var handlerQueue: DispatchQueue { get set }
    var vendorName: String? { get }
    var productCategory: String { get }
    var physicalInputProfile: GCPhysicalInputProfile { get }
}
open class GCPhysicalInputProfile: NSObject {
    open var elements: [String: GCControllerElement] { [:] }
    open var buttons: [String: GCControllerButtonInput] { [:] }
    open var axes: [String: GCControllerAxisInput] { [:] }
    open var dpads: [String: GCControllerDirectionPad] { [:] }
}
public enum GCControllerPlayerIndex: Int { case indexUnset = -1, index1 = 0, index2, index3, index4 }
open class GCController: NSObject, GCDevice {
    open var handlerQueue = DispatchQueue.main
    open var vendorName: String? { nil }
    open var productCategory: String { "" }
    open var physicalInputProfile: GCPhysicalInputProfile { .init() }
    open var playerIndex = GCControllerPlayerIndex.indexUnset
    open var isAttachedToDevice: Bool { false }
    open class var current: GCController? { nil }
    open class func controllers() -> [GCController] { [] }
    open class func startWirelessControllerDiscovery(completionHandler: (@Sendable () -> Void)? = nil) {}
    open class func stopWirelessControllerDiscovery() {}
}
public struct GCKeyCode: Hashable, RawRepresentable, Sendable { public var rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue } }
open class GCKeyboardInput: GCPhysicalInputProfile {
    open var keyChangedHandler: GCKeyboardValueChangedHandler?
    open var isAnyKeyPressed: Bool { false }
    open func button(forKeyCode code: GCKeyCode) -> GCControllerButtonInput? { nil }
}
open class GCKeyboard: NSObject, GCDevice {
    open var handlerQueue = DispatchQueue.main
    open var vendorName: String? { nil }
    open var productCategory: String { "" }
    open var physicalInputProfile: GCPhysicalInputProfile { .init() }
    open var keyboardInput: GCKeyboardInput? { nil }
    open class var coalesced: GCKeyboard? { nil }
}
public extension NSNotification.Name {
    static let GCControllerDidConnect = NSNotification.Name("GCControllerDidConnectNotification"), GCControllerDidDisconnect = NSNotification.Name("GCControllerDidDisconnectNotification")
    static let GCKeyboardDidConnect = NSNotification.Name("GCKeyboardDidConnectNotification"), GCKeyboardDidDisconnect = NSNotification.Name("GCKeyboardDidDisconnectNotification")
}
public let GCInputButtonA = "Button A", GCInputButtonB = "Button B", GCInputButtonX = "Button X", GCInputButtonY = "Button Y"
public let GCInputDirectionPad = "Direction Pad", GCInputLeftThumbstick = "Left Thumbstick", GCInputRightThumbstick = "Right Thumbstick"
public let GCInputLeftShoulder = "Left Shoulder", GCInputRightShoulder = "Right Shoulder", GCInputLeftTrigger = "Left Trigger", GCInputRightTrigger = "Right Trigger"
public let GCInputLeftThumbstickButton = "Left Thumbstick Button", GCInputRightThumbstickButton = "Right Thumbstick Button"
public let GCInputButtonHome = "Button Home", GCInputButtonMenu = "Button Menu", GCInputButtonOptions = "Button Options"
