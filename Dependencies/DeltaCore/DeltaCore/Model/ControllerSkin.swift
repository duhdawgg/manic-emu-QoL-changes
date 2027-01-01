//
//  ControllerSkin.swift
//  DeltaCore
//
//  Created by Riley Testut on 5/5/15.
//  Copyright © 2015 Riley Testut. All rights reserved.
//

import UIKit
import AudioToolbox

#if FRAMEWORK || STATIC_LIBRARY || SWIFT_PACKAGE
import ZIPFoundation
#endif

public let kUTTypeDeltaControllerSkin: CFString = "com.rileytestut.delta.skin" as CFString

private typealias RepresentationDictionary = [String: [String: AnyObject]]

public extension GameControllerInputType
{
    static let controllerSkin = GameControllerInputType("controllerSkin")
}

extension Archive
{
    func extract(_ entry: Entry) throws -> Data
    {
        var data = Data()
        _ = try self.extract(entry) { data.append($0) }
        
        return data
    }
}

extension ControllerSkin
{
    public enum Placement: String
    {
        case controller
        case app
    }
    
    public struct Screen
    {
        public typealias ID = String
        
        public var id: String
        
        public var inputFrame: CGRect?
        public var outputFrame: CGRect?
        
        public var filters: [CIFilter]?
        
        public var placement: Placement = .controller
        
        public var isTouchScreen: Bool = false
    }
}

@available(iOS 13, *)
extension ControllerSkin.Screen: Identifiable {}

public struct ControllerSkin: ControllerSkinProtocol
{
    public let name: String
    public let identifier: String
    public let gameType: GameType
    public let isDebugModeEnabled: Bool
    
    public let fileURL: URL
    
    private let representations: [Traits: Representation]
    private let imageCache = NSCache<NSString, UIImage>()
    /// QoL: the buttons' own pictures. Kept with the skin, so showing a skin again doesn't read and draw them again.
    private let buttonImageCache = NSCache<NSString, UIImage>()
    
    public var isSwapScreen: Bool = false
    public var isPlayCase: Bool = false
    
    public var soundID: SystemSoundID? = nil
    
    let archive: Archive
    
    public init?(fileURL: URL, initGameType: GameType? = nil, supportGameTypes: [GameType]? = nil)
    {
        self.fileURL = fileURL
        
        guard let archive = Archive(url: fileURL, accessMode: .read) else { return nil }
        self.archive = archive
        
        guard let infoEntry = archive["info.json"] else { return nil }
        
        do
        {
            let infoData = try archive.extract(infoEntry)
            
            guard let info = try JSONSerialization.jsonObject(with: infoData) as? [String: AnyObject] else { return nil }
            
            guard
                let name = info["name"] as? String,
                let identifier = info["identifier"] as? String,
                let isDebugModeEnabled = info["debug"] as? Bool,
                let representationsDictionary = info["representations"] as? RepresentationDictionary
            else { return nil }
            
            guard var gameTypeString = info["gameTypeIdentifier"] as? String else { return nil }
            var gameType: GameType
            if gameTypeString == "com.rileytestut.delta.game.genesis" {
                gameType = GameType("public.aoshuang.game.md")
            } else if gameTypeString == "com.Spookysoft.gamma.game.ps1" {
                gameType = GameType("public.aoshuang.game.ps1")
            } else {
                gameType = GameType(gameTypeString.replacingOccurrences(of: "com.rileytestut.delta", with: "public.aoshuang"))
            }
            
            if let initGameType, let supportGameTypes, gameType != initGameType {
                if supportGameTypes.contains(where: { $0 == gameType }) {
                    gameType = initGameType
                }
            }
            
            self.name = name
            self.identifier = identifier
            self.gameType = gameType
            self.isDebugModeEnabled = isDebugModeEnabled
            
            let representationsSet = ControllerSkin.parsedRepresentations(from: representationsDictionary, skinID: identifier)
            
            var representations = [Traits: Representation]()
            for representation in representationsSet
            {
                representations[representation.traits] = representation
            }
            self.representations = representations
            
            guard self.representations.count > 0 else { return nil }
        }
        catch let error as NSError
        {
            print("\(error) \(error.userInfo)")
            
            return nil
        }
        
        do {
            if let soundEntry = archive["sound.caf"] {
                let soundData = try archive.extract(soundEntry)
                var soundID: SystemSoundID = 0
                let soundPath = NSTemporaryDirectory().appending("/sound.caf")
                let soundUrl = URL(fileURLWithPath: soundPath)
                if FileManager.default.fileExists(atPath: soundPath) {
                    try FileManager.default.removeItem(atPath: soundPath)
                }
                try soundData.write(to: soundUrl)
                if FileManager.default.fileExists(atPath: soundPath) {
                    AudioServicesCreateSystemSoundID(soundUrl as CFURL, &soundID)
                    if soundID != 0 {
                        self.soundID = soundID
                    }
                }
            }
        } catch {
            print("Delta Core create sound failed: \(error)")
        }
        
    }
    
    // Sometimes, recursion really is the best solution ¯\_(ツ)_/¯
    private static func parsedRepresentations(from representationsDictionary: RepresentationDictionary, skinID: String, device: Device? = nil, displayType: DisplayType? = nil, orientation: Orientation? = nil) -> Set<Representation>
    {
        var representations = Set<Representation>()
        // QoL build (from upstream DeltaCore 003a87e): legacy skins put portrait/landscape right under the
        // device. A map that has display types must not be reparsed as .standard because of one key this
        // version doesn't know (e.g. a newer display type), or every layout after it in the loop is dropped.
        let hasDisplayType = device != nil && displayType == nil && representationsDictionary.keys.contains { DisplayType(rawValue: $0) != nil }
        
        for (key, dictionary) in representationsDictionary
        {
            if device == nil
            {
                guard let device = Device(rawValue: key) else { continue }
                
                switch device
                {
                case .iphone, .ipad:
                    guard let dictionary = dictionary as? RepresentationDictionary else { continue }
                    representations.formUnion(self.parsedRepresentations(from: dictionary, skinID: skinID, device: device))
                    
                case .tv:
                    //TODO: Support .portrait orientation for TV skins.
                    let traits = Traits(device: device, displayType: .standard, orientation: .landscape)
                    if let representation = Representation(skinID: skinID, traits: traits, dictionary: dictionary)
                    {
                        representations.insert(representation)
                    }
                }
            }
            else if displayType == nil
            {
                if let displayType = DisplayType(rawValue: key), let dictionary = dictionary as? RepresentationDictionary
                {
                    representations.formUnion(self.parsedRepresentations(from: dictionary, skinID: skinID, device: device, displayType: displayType))
                }
                else if !hasDisplayType
                {
                    // Key doesn't exist, so we continue with the same dictionary we're currently iterating, but pass in .standard for displayMode
                    representations.formUnion(self.parsedRepresentations(from: representationsDictionary, skinID: skinID, device: device, displayType: .standard))
                    
                    // Return early to prevent us from repeating the above step multiple times
                    return representations
                }
            }
            else if orientation == nil
            {
                guard
                    let device = device,
                    let displayType = displayType,
                    let orientation = Orientation(rawValue: key)
                else { continue }
                
                let traits = Traits(device: device, displayType: displayType, orientation: orientation)
                if let representation = Representation(skinID: skinID, traits: traits, dictionary: dictionary)
                {
                    representations.insert(representation)
                }
            }
        }
        
        return representations
    }
}

public extension ControllerSkin
{
    static func standardControllerSkin(for gameType: GameType) -> ControllerSkin?
    {
        guard
            let deltaCore = Delta.core(for: gameType),
            let fileURL = deltaCore.resourceBundle.url(forResource: deltaCore.name, withExtension: "manicskin")
        else { return nil }
        
        let controllerSkin = ControllerSkin(fileURL: fileURL)
        return controllerSkin
    }
}

public extension ControllerSkin
{
    func supports(_ traits: Traits) -> Bool
    {
        let representation = self.representations[traits]
        return representation != nil
    }
    
    func thumbstick(for item: ControllerSkin.Item, traits: Traits, preferredSize: Size) -> (UIImage, CGSize)?
    {
        guard let representation = self.representation(for: traits) else { return nil }
        guard let imageName = item.thumbstickImageName, let size = item.thumbstickSize else { return nil }
        guard let entry = self.archive[imageName] else { return nil }
        
        let cacheKey = imageName + self.cacheKey(for: traits, size: preferredSize)
        
        if let image = self.imageCache.object(forKey: cacheKey as NSString)
        {
            return (image, size)
        }
        
        let thumbstickImage: UIImage?
        
        do
        {
            let data = try self.archive.extract(entry)
            
            switch (imageName as NSString).pathExtension.lowercased()
            {
            case "pdf":
                let assetSize = AssetSize(size: preferredSize)
                guard let targetSize = assetSize.targetSize(for: representation.traits) else { return nil }
                
                let thumbstickSize = CGSize(width: size.width * targetSize.width, height: size.height * targetSize.height)
                thumbstickImage = UIImage.image(withPDFData: data, targetSize: thumbstickSize)
                
            default:
                thumbstickImage = UIImage(data: data, scale: 1.0)
            }
        }
        catch
        {
            print(error)
            
            return nil
        }
        
        guard let image = thumbstickImage else { return nil }
        
        self.imageCache.setObject(image, forKey: cacheKey as NSString)
        
        return (image, size)
    }
    
    func image(for traits: Traits, preferredSize: Size) -> UIImage?
    {
        guard let representation = self.representation(for: traits) else { return nil }
        
        let cacheKey = self.cacheKey(for: traits, size: preferredSize)
        
        if let image = self.imageCache.object(forKey: cacheKey as NSString)
        {
            return image
        }
        
        var returnedImage: UIImage? = nil
        
        switch preferredSize
        {
        case .small:
            if let image = self.image(for: representation, assetSize: AssetSize(size: .small)) { returnedImage = image }
            else if let image = self.image(for: representation, assetSize: AssetSize(size: .small, resizable: true)) { returnedImage = image }
            else if let image = self.image(for: representation, assetSize: AssetSize(size: .medium)) { returnedImage = image }
            else if let image = self.image(for: representation, assetSize: AssetSize(size: .large)) { returnedImage = image }
            
        case .medium:
            // First, attempt to load a medium image
            if let image = self.image(for: representation, assetSize: AssetSize(size: .medium)) { returnedImage = image }
                
                // If a medium image doesn't exist, fallback to trying to load a medium resizable image
            else if let image = self.image(for: representation, assetSize: AssetSize(size: .medium, resizable: true)) { returnedImage = image }
                
                // If neither medium nor resizable exists, check for a large image (because downscaling large is better than upscaling small)
            else if let image = self.image(for: representation, assetSize: AssetSize(size: .large)) { returnedImage = image }
                
                // If still no images exist, finally check the small image size
            else if let image = self.image(for: representation, assetSize: AssetSize(size: .small)) { returnedImage = image }
            
        case .large:
            if let image = self.image(for: representation, assetSize: AssetSize(size: .large)) { returnedImage = image }
            else if let image = self.image(for: representation, assetSize: AssetSize(size: .large, resizable: true)) { returnedImage = image }
            else if let image = self.image(for: representation, assetSize: AssetSize(size: .medium)) { returnedImage = image }
            else if let image = self.image(for: representation, assetSize: AssetSize(size: .small)) { returnedImage = image }
            
        }
        
        if let image = returnedImage
        {
            self.imageCache.setObject(image, forKey: cacheKey as NSString)
        }
        
        return returnedImage
    }
    
    /// QoL: a button's picture (a PDF in the skin file) at the size it's shown.
    internal func buttonImage(named name: String, targetSize: CGSize) -> UIImage?
    {
        let cacheKey = name + String(format: "-%.1fx%.1f", targetSize.width, targetSize.height)
        if let image = self.buttonImageCache.object(forKey: cacheKey as NSString)
        {
            return image
        }
        
        guard let entry = self.archive[name],
              let data = try? self.archive.extract(entry),
              let image = UIImage.image(withPDFData: data, targetSize: targetSize) else { return nil }
        
        self.buttonImageCache.setObject(image, forKey: cacheKey as NSString)
        return image
    }
    
    /// QoL: reads and draws the pictures this skin shows, so switching to it later doesn't hold the game up.
    /// Call it away from the main thread, and only while nothing else uses this skin (its file is read here).
    func preload(for traits: Traits, preferredSize: Size, containerSize: CGSize)
    {
        if #available(iOS 15, *), let image = self.image(for: traits, preferredSize: preferredSize), let decoded = image.preparingForDisplay()
        {
            self.imageCache.setObject(decoded, forKey: self.cacheKey(for: traits, size: preferredSize) as NSString)
        }
        
        for item in self.items(for: traits) ?? []
        {
            let targetSize = item.frame.scaled(to: CGRect(origin: .zero, size: containerSize)).size
            switch item.asset
            {
            case .button(let normal, let selected):
                [normal, selected].compactMap({ $0 }).forEach { _ = self.buttonImage(named: $0, targetSize: targetSize) }
            case .dpad(let normal):
                if let normal { _ = self.buttonImage(named: normal, targetSize: targetSize) }
            default:
                break
            }
            if item.kind == .thumbstick
            {
                _ = self.thumbstick(for: item, traits: traits, preferredSize: preferredSize)
            }
        }
    }
    
    func items(for traits: Traits) -> [Item]?
    {
        guard let representation = self.representation(for: traits) else { return nil }
        
        if isSwapScreen {
            //交换触摸屏
            var items = representation.items
            for (index, item) in items.enumerated() {
                if item.kind == .touchScreen, let screens = screens(for: traits), let touchScreenFrame = screens.first( where: { $0.isTouchScreen })?.outputFrame {
                    items[index].frame = touchScreenFrame
                    break
                }
            }
            return items
        }
        
        return representation.items
    }
    
    func isTranslucent(for traits: Traits) -> Bool?
    {
        guard let representation = self.representation(for: traits) else { return nil }
        return representation.isTranslucent
    }
    
    func gameScreenFrame(for traits: Traits) -> CGRect?
    {
        guard let representation = self.representation(for: traits) else { return nil }
        return representation.screens?.first?.outputFrame
    }
    
    func screens(for traits: Traits) -> [ControllerSkin.Screen]?
    {
        guard let representation = self.representation(for: traits) else { return nil }
        
        if isSwapScreen {
            if let screens = representation.screens, screens.count == 2, let first = screens.first, let second = screens.last {
                var firstScreen = first
                firstScreen.inputFrame = second.inputFrame
                var secondScreen = second
                secondScreen.inputFrame = first.inputFrame
                firstScreen.isTouchScreen = !first.isTouchScreen
                secondScreen.isTouchScreen = !second.isTouchScreen
                // QoL: each picture keeps its own shape in the slot it moves to (3DS screens are 5:3 and 4:3).
                firstScreen.outputFrame = ControllerSkin.swappedOutputFrame(first.outputFrame, picture: firstScreen.inputFrame,
                                                                            placement: first.placement, mappingSize: representation.aspectRatio)
                secondScreen.outputFrame = ControllerSkin.swappedOutputFrame(second.outputFrame, picture: secondScreen.inputFrame,
                                                                             placement: second.placement, mappingSize: representation.aspectRatio)
                return [firstScreen, secondScreen]
            }
        }
        
        return representation.screens
    }
    
    /// QoL: a swapped screen's picture fitted (centred, same shape) inside the slot it moves into.
    /// Slots that already have the picture's shape (DS: both 4:3) come back unchanged, so do frames that aren't
    /// in skin points (`app` placement) or are missing.
    static func swappedOutputFrame(_ slot: CGRect?, picture: CGRect?, placement: Placement, mappingSize: CGSize) -> CGRect?
    {
        guard placement == .controller, let slot, let picture,
              picture.width > 0, picture.height > 0, mappingSize.width > 0, mappingSize.height > 0 else { return slot }

        // outputFrame is stored relative to the skin's mapping size: work in skin points.
        let box = CGRect(x: slot.minX * mappingSize.width, y: slot.minY * mappingSize.height,
                         width: slot.width * mappingSize.width, height: slot.height * mappingSize.height)
        guard box.width > 0, box.height > 0 else { return slot }

        let pictureRatio = picture.width / picture.height
        let boxRatio = box.width / box.height
        guard abs(boxRatio / pictureRatio - 1) > 0.01 else { return slot }

        var fitted = box
        if boxRatio > pictureRatio
        {
            fitted.size.width = box.height * pictureRatio
            fitted.origin.x = box.midX - fitted.width / 2
        }
        else
        {
            fitted.size.height = box.width / pictureRatio
            fitted.origin.y = box.midY - fitted.height / 2
        }

        return CGRect(x: fitted.minX / mappingSize.width, y: fitted.minY / mappingSize.height,
                      width: fitted.width / mappingSize.width, height: fitted.height / mappingSize.height)
    }

    func aspectRatio(for traits: ControllerSkin.Traits) -> CGSize?
    {
        guard let representation = self.representation(for: traits) else { return nil }
        return representation.aspectRatio
    }
    
    func contentSize(for traits: ControllerSkin.Traits) -> CGSize?
    {
        //TODO: Support `contentSize` for JSON controller skins.
        return nil
    }
    
    func menuInsets(for traits: ControllerSkin.Traits) -> UIEdgeInsets?
    {
        guard let representation = self.representation(for: traits) else { return nil }
        return representation.menuInsets
    }
    
    public func switchView(for item: Item, traits: Traits, onImageSize: CGSize, offImageSize: CGSize) -> (UIImage?, UIImage?)? {
        guard let representation = self.representation(for: traits) else { return nil }
        var onImage: UIImage? = nil
        var offImage: UIImage? = nil
        var animation: ControllerSkin.Item.Animation? = nil
        
        if case let .switch(onImageStr, offImageStr) = item.asset {
            if let onImageStr, let entry = self.archive[onImageStr], let data = try? self.archive.extract(entry) {
                switch (onImageStr as NSString).pathExtension.lowercased() {
                case "pdf":
                    onImage = UIImage.image(withPDFData: data, targetSize: onImageSize)
                    
                default:
                    onImage = UIImage(data: data, scale: 1.0)
                }
            }
            
            if let offImageStr, let entry = self.archive[offImageStr], let data = try? self.archive.extract(entry) {
                switch (offImageStr as NSString).pathExtension.lowercased() {
                case "pdf":
                    offImage = UIImage.image(withPDFData: data, targetSize: offImageSize)
                    
                default:
                    offImage = UIImage(data: data, scale: 1.0)
                }
            }
        }
        if onImage == nil, offImage == nil {
            return nil
        } else if onImage == nil {
            return (offImage, offImage)
        } else if offImage == nil {
            return (onImage, onImage)
        } else {
            return (onImage, offImage)
        }
    }
}

private extension ControllerSkin
{
    func image(for representation: Representation, assetSize: AssetSize) -> UIImage?
    {
        guard let filename = representation.assets[assetSize], let entry = self.archive[filename] else { return nil }
        
        do
        {
            let data = try self.archive.extract(entry)
            
            let image: UIImage?
            
            switch assetSize
            {
            case .small, .medium, .large:
                guard let imageScale = assetSize.imageScale(for: representation.traits) else { return nil }
                image = UIImage(data: data, scale: imageScale)
                
            case .resizable:
                guard let targetSize = assetSize.targetSize(for: representation.traits) else { return nil }
                image = UIImage.image(withPDFData: data, targetSize: targetSize)
            }
            
            return image
        }
        catch
        {
            print(error)
            
            return nil
        }
    }
    
    func cacheKey(for traits: Traits, size: Size) -> String
    {
        return String(describing: traits) + "-" + String(describing: size)
    }
    
    func representation(for traits: Traits) -> Representation?
    {
        let representation = self.representations[traits]
        guard representation == nil else {
            return representation
        }
        
        guard let fallbackTraits = self.supportedTraits(for: traits) else {
            return nil
        }
        
        let fallbackRepresentation = self.representations[fallbackTraits]
        return fallbackRepresentation
    }
}

extension ControllerSkin
{
    public struct Item
    {
        public enum Kind: Equatable
        {
            case button
            case dPad
            case thumbstick
            case touchScreen
            case switchButton
        }
        
        public enum Inputs
        {
            case standard([Input])
            case directional(up: Input, down: Input, left: Input, right: Input)
            case touch(x: Input, y: Input)
            case `switch`(Input)
            
            public var allInputs: [Input] {
                switch self
                {
                case .standard(let inputs): return inputs
                case let .directional(up, down, left, right): return [up, down, left, right]
                case let .touch(x, y): return [x, y]
                case .switch(let input): return [input]
                }
            }
        }
        
        public enum Asset {
            case button(normal: String?, selected: String?)
            case dpad(normal: String?)
            case `switch`(on: String?, off: String?)
        }
        
        public struct Animation {
            var type: String
            var begin: CGRect
            var end: CGRect
        }
        public var animation: Animation?
        
        //switch
        public var selfRetracting: Bool = true
        
        public var asset: Asset?
        
        public var id: String
        
        public var kind: Kind
        public var inputs: Inputs
        
        public var frame: CGRect
        public var extendedFrame: CGRect
        
        public var placement: Placement
        
        fileprivate var thumbstickImageName: String?
        fileprivate var thumbstickSize: CGSize?
        
        fileprivate init?(id: String, dictionary: [String: AnyObject], extendedEdges: ExtendedEdges, mappingSize: CGSize)
        {
            guard
                let frameDictionary = dictionary["frame"] as? [String: CGFloat], let frame = CGRect(dictionary: frameDictionary)
            else { return nil }
            
            self.id = id
            
            if let inputs = dictionary["inputs"] as? [String]
            {
                self.kind = .button
                self.inputs = .standard(inputs.map { AnyInput(stringValue: $0, intValue: nil, type: .controller(.controllerSkin), itemID: id) })
            }
            else if let inputs = dictionary["inputs"] as? [String: String]
            {
                if let up = inputs["up"], let down = inputs["down"], let left = inputs["left"], let right = inputs["right"]
                {
                    let isContinuous: Bool
                    
                    if
                        let thumbstickDictionary = dictionary["thumbstick"] as? [String: Any],
                        let imageName = thumbstickDictionary["name"] as? String,
                        let width = thumbstickDictionary["width"] as? CGFloat,
                        let height = thumbstickDictionary["height"] as? CGFloat
                    {
                        self.thumbstickImageName = imageName
                        self.thumbstickSize = CGSize(width: CGFloat(width) / mappingSize.width, height: CGFloat(height) / mappingSize.height)
                        
                        self.kind = .thumbstick
                        isContinuous = true
                    }
                    else
                    {
                        self.kind = .dPad
                        isContinuous = false
                    }
                    
                    self.inputs = .directional(up: AnyInput(stringValue: up, intValue: nil, type: .controller(.controllerSkin), isContinuous: isContinuous, itemID: id),
                                               down: AnyInput(stringValue: down, intValue: nil, type: .controller(.controllerSkin), isContinuous: isContinuous, itemID: id),
                                               left: AnyInput(stringValue: left, intValue: nil, type: .controller(.controllerSkin), isContinuous: isContinuous, itemID: id),
                                               right: AnyInput(stringValue: right, intValue: nil, type: .controller(.controllerSkin), isContinuous: isContinuous, itemID: id))
                }
                else if let x = inputs["x"], let y = inputs["y"]
                {
                    self.kind = .touchScreen
                    self.inputs = .touch(x: AnyInput(stringValue: x, intValue: nil, type: .controller(.controllerSkin), isContinuous: true, itemID: id),
                                         y: AnyInput(stringValue: y, intValue: nil, type: .controller(.controllerSkin), isContinuous: true, itemID: id))
                }
                else
                {
                    return nil
                }
            }
            else if let input = dictionary["inputs"] as? String {
                self.kind = .switchButton
                self.inputs = .switch(AnyInput(stringValue: input, intValue: nil, type: .controller(.controllerSkin), itemID: id))
                self.selfRetracting = (dictionary["selfRetracting"] as? Bool) ?? true
            }
            else
            {
                return nil
            }
            
            //获取动画配置
            var tempAnimation: Animation? = nil
            if let animation = dictionary["animation"] as? [String: Any],
               let type = animation["type"] as? String,
               let begin = animation["begin"] as? [String: CGFloat],
               let beginRect = CGRect(dictionary: begin),
               let end = animation["end"] as? [String: CGFloat],
               let endRect = CGRect(dictionary: end) {
                tempAnimation = Animation(type: type, begin: beginRect, end: endRect)
            }
            
            let overrideExtendedEdges = ExtendedEdges(dictionary: dictionary["extendedEdges"] as? [String: CGFloat])
            
            var extendedEdges = extendedEdges
            extendedEdges.top = overrideExtendedEdges.top ?? extendedEdges.top
            extendedEdges.bottom = overrideExtendedEdges.bottom ?? extendedEdges.bottom
            extendedEdges.left = overrideExtendedEdges.left ?? extendedEdges.left
            extendedEdges.right = overrideExtendedEdges.right ?? extendedEdges.right
            
            var extendedFrame = frame
            extendedFrame.origin.x -= extendedEdges.left ?? 0
            extendedFrame.origin.y -= extendedEdges.top ?? 0
            extendedFrame.size.width += (extendedEdges.left ?? 0) + (extendedEdges.right ?? 0)
            extendedFrame.size.height += (extendedEdges.top ?? 0) + (extendedEdges.bottom ?? 0)
            
            if let rawPlacement = dictionary["placement"] as? String, let placement = Placement(rawValue: rawPlacement)
            {
                self.placement = placement
            }
            else
            {
                // Fall back to `controller` placement if it wasn't specified for backwards compatibility.
                self.placement = .controller
            }
            
            switch self.placement
            {
            case .controller:
                // Convert frames to relative values.
                let scaleTransform = CGAffineTransform(scaleX: 1.0 / mappingSize.width, y: 1.0 / mappingSize.height)
                self.frame = frame.applying(scaleTransform)
                self.extendedFrame = extendedFrame.applying(scaleTransform)
                if var tempAnimation {
                    tempAnimation.begin = tempAnimation.begin.applying(scaleTransform)
                    tempAnimation.end = tempAnimation.end.applying(scaleTransform)
                    self.animation = tempAnimation
                }
                
            case .app:
                // `app` placement already uses relative values.
                self.frame = frame
                self.extendedFrame = extendedFrame
                self.animation = tempAnimation
            }
        }
    }
}

extension ControllerSkin.Item: Hashable
{
    public typealias ID = String
    
    public static func ==(lhs: ControllerSkin.Item, rhs: ControllerSkin.Item) -> Bool
    {
        guard
            lhs.kind == rhs.kind,
            lhs.thumbstickImageName == rhs.thumbstickImageName, lhs.thumbstickSize == rhs.thumbstickSize,
            lhs.inputs.allInputs.map({ $0.stringValue }) == rhs.inputs.allInputs.map({ $0.stringValue }),
            lhs.frame == rhs.frame && lhs.extendedFrame == rhs.extendedFrame
        else { return false }
        
        return true
    }
    
    public func hash(into hasher: inout Hasher)
    {
        switch self.kind
        {
        case .button: hasher.combine(0)
        case .dPad: hasher.combine(1)
        case .thumbstick: hasher.combine(2)
        case .touchScreen: hasher.combine(3)
        case .switchButton: hasher.combine(4)
        }
        
        hasher.combine(self.thumbstickImageName)
        hasher.combine(self.thumbstickSize?.width)
        hasher.combine(self.thumbstickSize?.height)
        
        for input in self.inputs.allInputs
        {
            hasher.combine(input.stringValue)
        }
        
        for frame in [self.frame, self.extendedFrame]
        {
            hasher.combine(frame.origin.x)
            hasher.combine(frame.origin.y)
            hasher.combine(frame.width)
            hasher.combine(frame.height)
        }
    }
}

@available(iOS 13, *)
extension ControllerSkin.Item: Identifiable {}

private extension ControllerSkin
{
    static func itemID(forSkinID skinID: String, traits: ControllerSkin.Traits, index: Int) -> String
    {
        let id = [skinID, traits.description, "\(index)"].joined(separator: "_")
        return id
    }
    
    struct ExtendedEdges
    {
        var top: CGFloat?
        var bottom: CGFloat?
        var left: CGFloat?
        var right: CGFloat?
        
        init(dictionary: [String: CGFloat]?)
        {
            self.top = dictionary?["top"]
            self.bottom = dictionary?["bottom"]
            self.left = dictionary?["left"]
            self.right = dictionary?["right"]
        }
    }
    
    enum AssetSize: RawRepresentable, Hashable
    {
        case small
        case medium
        case large
        indirect case resizable(assetSize: AssetSize?)
        
        // If we're resizable, return our associated AssetSize
        // Otherwise, we just return self
        var unwrapped: AssetSize?
        {
            if case .resizable(let size) = self
            {
                if let size = size
                {
                    return size
                }
                else
                {
                    return nil
                }
            }
            else
            {
                return self
            }
        }
        
        /// Hashable
        var hashValue: Int {
            return self.rawValue.hashValue
        }
        
        /// RawRepresentable
        typealias RawValue = String
        
        var rawValue: String {
            switch self
            {
            case .small:     return "small"
            case .medium:    return "medium"
            case .large:     return "large"
            case .resizable: return "resizable"
            }
        }
        
        init?(rawValue: String)
        {
            switch rawValue
            {
            case "small":     self = .small
            case "medium":    self = .medium
            case "large":     self = .large
            case "resizable": self = .resizable(assetSize: nil)
            default:          return nil
            }
        }
        
        init(size: Size, resizable: Bool = false)
        {
            switch size
            {
            case .small:  self = .small
            case .medium: self = .medium
            case .large:  self = .large
            }
            
            if resizable
            {
                self = .resizable(assetSize: self)
            }
        }
        
        // Should always be used over the associated value for .resizable because it handles orientation
        func targetSize(for traits: ControllerSkin.Traits) -> CGSize?
        {
            guard let assetSize = self.unwrapped else { return nil }
            
            var targetSize: CGSize
            
            switch (traits.device, traits.displayType, assetSize)
            {
            case (.iphone, .standard, .small): targetSize = CGSize(width: 320, height: 568)
            case (.iphone, .standard, .medium): targetSize = CGSize(width: 375, height: 667)
            case (.iphone, .standard, .large): targetSize = CGSize(width: 414, height: 736)
                
            case (.iphone, .duo, _): targetSize = CGSize(width: 609, height: 866)
                
            case (.iphone, .edgeToEdge, _): targetSize = CGSize(width: 375, height: 812)
            case (.iphone, .splitView, _): return nil
                
            case (.ipad, _,  .small): targetSize = CGSize(width: 768, height: 1024)
            case (.ipad, _, .medium): targetSize = CGSize(width: 834, height: 1112)
            case (.ipad, _, .large): targetSize = CGSize(width: 1024, height: 1366)
                
            case (.tv, _, _): targetSize = CGSize(width: 1080, height: 1920)
                
            case (_, _, .resizable): return nil
            }
            
            switch traits.orientation
            {
            case .portrait: break
            case .landscape: targetSize = CGSize(width: targetSize.height, height: targetSize.width)
            }
            
            return targetSize
        }
        
        func imageScale(for traits: ControllerSkin.Traits) -> CGFloat?
        {
            guard let assetSize = self.unwrapped else { return nil }
            
            switch (traits.device, traits.displayType, assetSize)
            {
            case (.iphone, .standard, .small): return 2.0
            case (.iphone, .standard, .medium): return 2.0
            case (.iphone, .standard, .large): return 3.0
                
            case (.iphone, .duo, _): return 3.0
            case (.iphone, .edgeToEdge, _): return 3.0
            case (.iphone, .splitView, _): return nil
                
            case (.ipad, _, _): return 2.0
                
            case (.tv, _, .small): return 1.0
            case (.tv, _, .medium): return 2.0
            case (.tv, _, .large): return 2.0
                
            case (_, _, .resizable): return nil
            }
        }
    }
    
    struct Representation: Hashable, CustomStringConvertible
    {
        let traits: Traits
        
        let assets: [AssetSize: String]
        let isTranslucent: Bool
        let screens: [Screen]?
        let aspectRatio: CGSize
        
        let items: [Item]
        
        let menuInsets: UIEdgeInsets?
        
        /// CustomStringConvertible
        var description: String {
            return self.traits.description
        }
        
        init?(skinID: String, traits: Traits, dictionary: [String: AnyObject])
        {
            let mappingSize: CGSize
            if let mappingSizeDictionary = dictionary["mappingSize"] as? [String: CGFloat], let size = CGSize(dictionary: mappingSizeDictionary)
            {
                mappingSize = size
            }
            else if traits.device == .tv
            {
                // mappingSize is optional for TV skins, so assume 1920x1080 if not provided.
                mappingSize = CGSize(width: 1920, height: 1080)
            }
            else
            {
                // Non-TV skins must include mappingSize.
                return nil
            }
            
            self.traits = traits
            self.aspectRatio = mappingSize
            
            if let menuInsetsDictionary = dictionary["menuInsets"] as? [String: CGFloat]
            {
                self.menuInsets = UIEdgeInsets(dictionary: menuInsetsDictionary)
            }
            else
            {
                self.menuInsets = nil
            }
            
            // Controller skins with no items or assets are now supported.
            let itemsArray = dictionary["items"] as? [[String: AnyObject]] ?? []
            let assetsDictionary = dictionary["assets"] as? [String: String] ?? [:]
            
            let extendedEdges = ExtendedEdges(dictionary: dictionary["extendedEdges"] as? [String: CGFloat])
            
            var items = [Item]()
            for (index, dictionary) in zip(0..., itemsArray)
            {
                let itemID = ControllerSkin.itemID(forSkinID: skinID, traits: traits, index: index)
                if var item = Item(id: itemID, dictionary: dictionary, extendedEdges: extendedEdges, mappingSize: mappingSize)
                {
                    if let assetDic = dictionary["asset"] as? [String: String] {
                        //添加按压效果的素材
                        if item.kind == .button {
                            item.asset = .button(normal: assetDic["normal"] ?? nil, selected: assetDic["selected"] ?? nil)
                        } else if item.kind == .dPad {
                            item.asset = .dpad(normal: assetDic["normal"] ?? nil)
                        } else if item.kind == .switchButton {
                            item.asset = .switch(on: assetDic["selected"], off: assetDic["normal"])
                        }
                    }
                    items.append(item)
                }
            }
            self.items = items
            
            var assets = [AssetSize: String]()
            for (key, value) in assetsDictionary
            {
                if let size = AssetSize(rawValue: key)
                {
                    assets[size] = value
                }
            }
            self.assets = assets
            
            // Controller skins with no assets are now supported.
            // guard self.assets.count > 0 else { return nil }
            
            self.isTranslucent = dictionary["translucent"] as? Bool ?? false
            
            if
                let gameScreenFrameDictionary = dictionary["gameScreenFrame"] as? [String: CGFloat],
                let gameScreenFrame = CGRect(dictionary: gameScreenFrameDictionary)
            {
                let scaleTransform = CGAffineTransform(scaleX: 1.0 / mappingSize.width, y: 1.0 / mappingSize.height)
                let frame = gameScreenFrame.applying(scaleTransform)
                
                let id = ControllerSkin.itemID(forSkinID: skinID, traits: traits, index: 0)
                self.screens = [Screen(id: id, inputFrame: nil, outputFrame: frame)]
            }
            else if let screensArray = dictionary["screens"] as? [[String: Any]]
            {
                let scaleTransform = CGAffineTransform(scaleX: 1.0 / mappingSize.width, y: 1.0 / mappingSize.height)
                
                let screens = zip(0..., screensArray).compactMap { (index, screenDictionary) -> Screen? in
                    var inputFrame: CGRect?
                    if let dictionary = screenDictionary["inputFrame"] as? [String: CGFloat], let frame = CGRect(dictionary: dictionary)
                    {
                        inputFrame = frame
                    }
                    
                    var outputFrame: CGRect?
                    if let dictionary = screenDictionary["outputFrame"] as? [String: CGFloat], let frame = CGRect(dictionary: dictionary)
                    {
                        outputFrame = frame
                    }
                    
                    let screenPlacement: Placement
                    if let rawPlacement = screenDictionary["placement"] as? String, let placement = Placement(rawValue: rawPlacement)
                    {
                        screenPlacement = placement
                    }
                    else
                    {
                        // Fall back to `app` placement if outputFrame is nil, otherwise fall back to `controller`.
                        // This preserves backwards compatibility for existing skins (which required non-nil outputFrame and assumed `controller` placement),
                        // but allows newer skins to assume `app` screen placement by default (which is the preferred method going forward).
                        screenPlacement = (outputFrame == nil) ? .app : .controller
                    }
                    
                    switch screenPlacement
                    {
                    case .controller:
                        // Convert outputFrame to relative values.
                        outputFrame = outputFrame?.applying(scaleTransform)
                        
                    case .app:
                        // `app` placement already uses relative values.
                        break
                    }
                    
                    var filters: [CIFilter]?
                    if let filtersArray = screenDictionary["filters"] as? [[String: Any]]
                    {
                        filters = filtersArray.compactMap { (dictionary) -> CIFilter? in
                            guard let name = dictionary["name"] as? String else { return nil }
                            let parameters = dictionary["parameters"] as? [String: Any]
                            
                            guard let filter = CIFilter(name: name) else { return nil }
                            
                            for (parameter, value) in parameters ?? [:]
                            {
                                guard let attribute = filter.attributes[parameter] as? [String: Any] else { continue }
                                guard let className = attribute[kCIAttributeClass] as? String else { continue }
                                guard let attributeType = attribute[kCIAttributeType] as? String else { continue }
                                
                                let mappedValue: Any
                                
                                switch (className, value)
                                {
                                case (NSStringFromClass(NSNumber.self), let value as NSNumber):
                                    mappedValue = value
                                    
                                case (NSStringFromClass(CIVector.self), let value as [String: CGFloat]):
                                    guard let x = value["x"], let y = value["y"] else { continue }
                                    
                                    if let width = value["width"], let height = value["height"]
                                    {
                                        let vector = CIVector(cgRect: CGRect(x: x, y: y, width: width, height: height))
                                        mappedValue = vector
                                    }
                                    else
                                    {
                                        let vector = CIVector(x: x, y: y)
                                        mappedValue = vector
                                    }
                                    
                                case (NSStringFromClass(CIColor.self), let value as [String: CGFloat]):
                                    guard let red = value["r"], let green = value["g"], let blue = value["b"] else { continue }
                                    
                                    let alpha = value["a"] ?? 255.0
                                    
                                    let color = CIColor(red: red / 255.0, green: green / 255.0, blue: blue / 255.0, alpha: alpha / 255.0)
                                    mappedValue = color
                                    
                                case (NSStringFromClass(NSValue.self), let value as [String: CGFloat]) where attributeType == kCIAttributeTypeTransform:
                                    let transform: CGAffineTransform
                                    
                                    if let angle = value["rotation"]
                                    {
                                        let radians = angle * .pi / 180
                                        transform = CGAffineTransform.identity.rotated(by: radians)
                                    }
                                    else
                                    {
                                        let x = value["scaleX"] ?? 1
                                        let y = value["scaleY"] ?? 1
                                        
                                        transform = CGAffineTransform(scaleX: x, y: y)
                                    }
                                    
                                    let value = NSValue(cgAffineTransform: transform)
                                    mappedValue = value
                                                                        
                                default: continue
                                }
                                
                                filter.setValue(mappedValue, forKey: parameter)
                            }
                            
                            return filter
                        }
                    }
                    
                    var isTouchScreen = false
                    if let outputFrame
                    {
                        isTouchScreen = items.contains { item in
                            guard item.kind == .touchScreen else { return false }
                            return item.extendedFrame.contains(outputFrame)
                        }
                    }
                    
                    let id = ControllerSkin.itemID(forSkinID: skinID, traits: traits, index: index)
                    let screen = Screen(id: id, inputFrame: inputFrame, outputFrame: outputFrame, filters: filters, placement: screenPlacement, isTouchScreen: isTouchScreen)
                    return screen
                }
                
                self.screens = screens
            }
            else
            {
                self.screens = nil
            }
        }
        
        /// Equatable
        static func ==(lhs: ControllerSkin.Representation, rhs: ControllerSkin.Representation) -> Bool
        {
            return lhs.traits == rhs.traits
        }
        
        /// Hashable
        func hash(into hasher: inout Hasher)
        {
            hasher.combine(self.traits)
        }
    }
}
