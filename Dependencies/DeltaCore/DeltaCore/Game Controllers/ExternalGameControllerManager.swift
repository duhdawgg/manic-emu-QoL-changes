//
//  ExternalGameControllerManager.swift
//  DeltaCore
//
//  Created by Riley Testut on 8/20/15.
//  Copyright © 2015 Riley Testut. All rights reserved.
//

import Foundation
import GameController

private let ExternalKeyboardStatusDidChange: @convention(c) (CFNotificationCenter?, UnsafeMutableRawPointer?, CFNotificationName?, UnsafeRawPointer?, CFDictionary?) -> Void = {
    (notificationCenter, observer, name, object, userInfo) in
    
    if ExternalGameControllerManager.shared.isKeyboardConnected
    {
        NotificationCenter.default.post(name: .externalKeyboardDidConnect, object: nil)
    }
    else
    {
        NotificationCenter.default.post(name: .externalKeyboardDidDisconnect, object: nil)
    }
}

public extension Notification.Name
{
    static let externalGameControllerDidConnect = Notification.Name("ExternalGameControllerDidConnectNotification")
    static let externalGameControllerDidDisconnect = Notification.Name("ExternalGameControllerDidDisconnectNotification")
    
    static let externalKeyboardDidConnect = Notification.Name("ExternalKeyboardDidConnect")
    static let externalKeyboardDidDisconnect = Notification.Name("ExternalKeyboardDidDisconnect")
    
    static let externalGameControllerDidPress = Notification.Name("ExternalGameControllerDidPressNotification")
    static let externalGameControllerDidRelease = Notification.Name("ExternalGameControllerDidReleaseNotification")
}

public class ExternalGameControllerManager: UIResponder
{
    public static let shared = ExternalGameControllerManager()
    
    //MARK: - Properties -
    /** Properties **/
    public private(set) var connectedControllers: [GameController] = []
    
    public var automaticallyAssignsPlayerIndexes: Bool
    
    public var forceSetPlayerIndex: Int? = nil
    
    public var deadZone: Float = 0.0 {
        didSet {
            connectedControllers.forEach {
                if let mfi = $0 as? MFiGameController {
                    mfi.deadZone = deadZone
                }
            }
        }
    }
    
    internal var keyboardController: KeyboardGameController? {
        let keyboardController = self.connectedControllers.lazy.compactMap { $0 as? KeyboardGameController }.first
        return keyboardController
    }
    
    internal var prefersModernKeyboardHandling: Bool {
        // The keyboard now uniformly goes through GCKeyboard (raw HID key states), and no longer uses the legacy path of the private API handleKeyUIEvent:
        // 1. The legacy path doesn't work on macOS (isiOSAppOnMac);
        // 2. The legacy path relies on the responder chain, and when a key combination hits a UIKeyCommand/system shortcut, the event gets consumed by UIKit;
        // 3. GCKeyboard collects globally, so there's no need for ControllerView to become the first responder.
        return true
    }
    
    // Set it to false for scenarios like DOS where the hardware keyboard is handled directly (pressesBegan → LibretroCore),  
    // to avoid keyboard events also being sent to the game through KeyboardGameController, which would cause duplicate input.
    public var isKeyboardInputEnabled = true
    
    /// The first free player number.
    /// QoL: a keyboard doesn't take one from a controller, or the other way around. With both connected (some controllers
    /// can also connect as a keyboard), the second one was player 2, so most games didn't react to it.
    private func nextAvailablePlayerIndex(for controller: GameController) -> Int {
        //If a forced sequence number is set, then all peripherals will be set to that forced sequence number.
        if let forceSetPlayerIndex = forceSetPlayerIndex {
            return forceSetPlayerIndex
        }
        let isKeyboard = controller is KeyboardGameController
        var playerIndex = 0
        while self.connectedControllers.contains(where: { ($0 is KeyboardGameController) == isKeyboard && $0.playerIndex == playerIndex })
        {
            playerIndex += 1
        }
        return playerIndex
    }
    
    private override init()
    {
#if targetEnvironment(simulator)
        self.automaticallyAssignsPlayerIndexes = false
#else
        self.automaticallyAssignsPlayerIndexes = true
#endif
        
        super.init()
    }
}

//MARK: - Discovery -
/** Discovery **/
public extension ExternalGameControllerManager
{
    func startMonitoring()
    {
        for controller in GCController.controllers()
        {
            self.add(controller)
        }
        
        if self.isKeyboardConnected
        {
            let keyboard = self.prefersModernKeyboardHandling ? GCKeyboard.coalesced : nil
            let keyboardController = KeyboardGameController(keyboard: keyboard)
            self.add(keyboardController)
        }
        
        NotificationCenter.default.addObserver(self, selector: #selector(ExternalGameControllerManager.mfiGameControllerDidConnect(_:)), name: .GCControllerDidConnect, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(ExternalGameControllerManager.mfiGameControllerDidDisconnect(_:)), name: .GCControllerDidDisconnect, object: nil)
        
        NotificationCenter.default.addObserver(self, selector: #selector(ExternalGameControllerManager.keyboardDidConnect(_:)), name: .externalKeyboardDidConnect, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(ExternalGameControllerManager.keyboardDidDisconnect(_:)), name: .externalKeyboardDidDisconnect, object: nil)
        
        if #available(iOS 14, *)
        {
            NotificationCenter.default.addObserver(self, selector: #selector(ExternalGameControllerManager.gcKeyboardDidConnect(_:)), name: .GCKeyboardDidConnect, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(ExternalGameControllerManager.gcKeyboardDidDisconnect(_:)), name: .GCKeyboardDidDisconnect, object: nil)
        }
        else
        {
            let notificationCenter = CFNotificationCenterGetDarwinNotifyCenter()
            CFNotificationCenterAddObserver(notificationCenter, nil, ExternalKeyboardStatusDidChange, "GSEventHardwareKeyboardAttached" as CFString, nil, .deliverImmediately)
        }
    }
    
    func stopMonitoring()
    {
        NotificationCenter.default.removeObserver(self, name: .GCControllerDidConnect, object: nil)
        NotificationCenter.default.removeObserver(self, name: .GCControllerDidDisconnect, object: nil)
        
        NotificationCenter.default.removeObserver(self, name: .externalKeyboardDidConnect, object: nil)
        NotificationCenter.default.removeObserver(self, name: .externalKeyboardDidDisconnect, object: nil)
        
        self.connectedControllers.removeAll()
    }
    
    func startWirelessControllerDiscovery(withCompletionHandler completionHandler: (() -> Void)?)
    {
        GCController.startWirelessControllerDiscovery(completionHandler: completionHandler)
    }
    
    func stopWirelessControllerDiscovery()
    {
        GCController.stopWirelessControllerDiscovery()
    }
}

//MARK: - External Keyboard -
public extension ExternalGameControllerManager
{
    // Implementation based on Ian McDowell's tweet: https://twitter.com/ian_mcdowell/status/844572113759547392
    var isKeyboardConnected: Bool {
        if #available(iOS 14, *)
        {
            return GCKeyboard.coalesced != nil
        }
        else
        {
            guard let uiKeyboardClass: AnyObject = NSClassFromString("UIKeyboard") else { return false }
            
            let selector = NSSelectorFromString("shouldMinimizeForHardwareKeyboard")
            guard uiKeyboardClass.responds(to: selector) else { return false }
            
            if let _ = uiKeyboardClass.perform(selector)
            {
                // Returns non-nil value when true, so return true ourselves.
                return true
            }
            
            return false
        }
    }
    
    override func keyPressesBegan(_ presses: Set<KeyPress>, with event: UIEvent)
    {
        for case let keyboardController as KeyboardGameController in self.connectedControllers
        {
            keyboardController.keyPressesBegan(presses, with: event)
        }
    }
    
    override func keyPressesEnded(_ presses: Set<KeyPress>, with event: UIEvent)
    {
        for case let keyboardController as KeyboardGameController in self.connectedControllers
        {
            keyboardController.keyPressesEnded(presses, with: event)
        }
    }
}

//MARK: - Managing Controllers -
private extension ExternalGameControllerManager
{
    func add(_ controller: GameController)
    {
        if self.automaticallyAssignsPlayerIndexes
        {
            let playerIndex = self.nextAvailablePlayerIndex(for: controller)
            controller.playerIndex = playerIndex
        }
        
        self.connectedControllers.append(controller)
        
        NotificationCenter.default.post(name: .externalGameControllerDidConnect, object: controller)
    }
    
    func remove(_ controller: GameController)
    {
        guard let index = self.connectedControllers.firstIndex(where: { $0.isEqual(controller) }) else { return }
        
        NotificationDebouncer.shared.clearKeys(for: controller)
        AnalogInputCoalescer.shared.cancelPending()
        self.connectedControllers.remove(at: index)
        
        NotificationCenter.default.post(name: .externalGameControllerDidDisconnect, object: controller)
    }
}

//MARK: - MFi Game Controllers -
private extension ExternalGameControllerManager
{
    @objc func mfiGameControllerDidConnect(_ notification: Notification)
    {
        guard let controller = notification.object as? GCController else { return }
        
        self.add(controller)
    }
    
    func add(_ controller: GCController)
    {
        // QoL: one that was already there when the app started can be reported again. Twice in the list, it would be player 2.
        guard !self.connectedControllers.contains(where: { ($0 as? MFiGameController)?.controller == controller }) else { return }
        
        let externalController = MFiGameController(controller: controller)
        externalController.deadZone = deadZone
        self.add(externalController)
    }
    
    @objc func mfiGameControllerDidDisconnect(_ notification: Notification)
    {
        guard let controller = notification.object as? GCController else { return }
        
        for externalController in self.connectedControllers
        {
            guard let mfiController = externalController as? MFiGameController else { continue }
            
            if mfiController.controller == controller
            {
                self.remove(externalController)
            }
        }
    }
    
    @available(iOS 14.0, *)
    @objc func gcKeyboardDidConnect(_ notification: Notification)
    {
        NotificationCenter.default.post(name: .externalKeyboardDidConnect, object: nil)
    }
    
    @available(iOS 14.0, *)
    @objc func gcKeyboardDidDisconnect(_ notification: Notification)
    {
        NotificationCenter.default.post(name: .externalKeyboardDidDisconnect, object: nil)
    }
}

//MARK: - Keyboard Game Controllers -
private extension ExternalGameControllerManager
{
    @objc func keyboardDidConnect(_ notification: Notification)
    {
        guard self.keyboardController == nil else { return }
        
        let keyboard = self.prefersModernKeyboardHandling ? GCKeyboard.coalesced : nil
        let keyboardController = KeyboardGameController(keyboard: keyboard)
        self.add(keyboardController)
    }
    
    @objc func keyboardDidDisconnect(_ notification: Notification)
    {
        guard let keyboardController = self.keyboardController else { return }
        
        self.remove(keyboardController)
    }
}
