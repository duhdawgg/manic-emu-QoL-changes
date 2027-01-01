@_exported import Foundation
@_exported import ObjectiveC
public struct CGAffineTransform: Equatable { public var a=0.0; public init(){}; public init(scaleX: CGFloat, y: CGFloat){}; public init(translationX: CGFloat, y: CGFloat){}; public init(rotationAngle: CGFloat){}; public static let identity = CGAffineTransform(); public func scaledBy(x: CGFloat, y: CGFloat)->CGAffineTransform {self}; public func translatedBy(x: CGFloat, y: CGFloat)->CGAffineTransform {self}; public func concatenating(_ t: CGAffineTransform)->CGAffineTransform {self} }
public extension CGRect { func applying(_ t: CGAffineTransform) -> CGRect { self } }
public extension CGPoint { func applying(_ t: CGAffineTransform) -> CGPoint { self } }
public extension CGSize { func applying(_ t: CGAffineTransform) -> CGSize { self } }
public typealias CGImage = NSObject
public typealias CGColor = NSObject
public typealias CGContext = NSObject
open class CALayer: NSObject { public var cornerRadius: CGFloat = 0; public var opacity: Float = 0; public var borderWidth: CGFloat = 0; public var zPosition: CGFloat = 0; public var frame = CGRect.zero; public var isHidden = false; public var mask: CALayer?; public var contents: Any?; open func removeFromSuperlayer(){}; open func addSublayer(_ l: CALayer){}; open func setNeedsDisplay(){}; open func add(_ anim: CAAnimation, forKey key: String?){} }
public struct CAMediaTimingFunctionName: RawRepresentable, Hashable, Sendable { public var rawValue: String; public init(rawValue: String){self.rawValue=rawValue}; public static let linear = Self(rawValue: "linear"), easeIn = Self(rawValue: "easeIn"), easeOut = Self(rawValue: "easeOut"), easeInEaseOut = Self(rawValue: "easeInEaseOut") }
open class CAMediaTimingFunction: NSObject { public convenience init(name: CAMediaTimingFunctionName) { self.init() } }
open class CAAnimation: NSObject { open var timingFunction: CAMediaTimingFunction?; open var duration: TimeInterval = 0 }
public struct CATransitionType: RawRepresentable, Hashable, Sendable { public var rawValue: String; public init(rawValue: String){self.rawValue=rawValue}; public static let fade = Self(rawValue: "fade"), moveIn = Self(rawValue: "moveIn"), push = Self(rawValue: "push"), reveal = Self(rawValue: "reveal") }
public struct CATransitionSubtype: RawRepresentable, Hashable, Sendable { public var rawValue: String; public init(rawValue: String){self.rawValue=rawValue}; public static let fromRight = Self(rawValue: "fromRight"), fromLeft = Self(rawValue: "fromLeft"), fromTop = Self(rawValue: "fromTop"), fromBottom = Self(rawValue: "fromBottom") }
open class CATransition: CAAnimation { open var type: CATransitionType = .fade; open var subtype: CATransitionSubtype? }
open class CAMetalLayer: CALayer {}
public struct UIEdgeInsets: Equatable { public var top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat; public init(top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat){self.top=top;self.left=left;self.bottom=bottom;self.right=right}; public init(){self.init(top:0,left:0,bottom:0,right:0)}; public static let zero = UIEdgeInsets() }
public struct UIRectEdge: OptionSet { public let rawValue: UInt; public init(rawValue: UInt){self.rawValue=rawValue}; public static let all = UIRectEdge(rawValue: 15); public static let top = UIRectEdge(rawValue: 1) }
@preconcurrency @MainActor open class UIResponder: NSObject { open var next: UIResponder? { nil }
  open func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}; open func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}; open func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}; open func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
  open var canBecomeFirstResponder: Bool { false }; open func becomeFirstResponder() -> Bool { false }; open func resignFirstResponder() -> Bool { false }; open var isFirstResponder: Bool { false } }
@preconcurrency @MainActor open class UITouch: NSObject { public enum Phase: Int { case began, moved, stationary, ended, cancelled }; public enum TouchType: Int { case direct, indirect, pencil }
  open var timestamp: TimeInterval { 0 }; open var phase: Phase { .began }; open var type: TouchType { .direct }; open var view: UIView? { nil }; open var window: UIWindow? { nil }
  open func location(in view: UIView?) -> CGPoint { .zero }; open func previousLocation(in view: UIView?) -> CGPoint { .zero } }
@preconcurrency @MainActor open class UIEvent: NSObject { open var allTouches: Set<UITouch>? { nil }; open var timestamp: TimeInterval { 0 }; open func touches(for view: UIView) -> Set<UITouch>? { nil } }
@preconcurrency @MainActor public protocol UIGestureRecognizerDelegate: NSObjectProtocol {}
@preconcurrency @MainActor open class UIGestureRecognizer: NSObject {
  public enum State: Int, Sendable { case possible, began, changed, ended, cancelled, failed; public static var recognized: State { .ended } }
  public init(target: Any?, action: Selector?) {}
  public convenience override init() { self.init(target: nil, action: nil) }
  open weak var delegate: (any UIGestureRecognizerDelegate)?
  open var isEnabled = true; open var view: UIView? { nil }; open var cancelsTouchesInView = true; open var delaysTouchesBegan = false; open var delaysTouchesEnded = true; open var numberOfTouches: Int { 0 }
  open func location(in view: UIView?) -> CGPoint { .zero }
  open var state: State = .possible   // settable through UIKit.UIGestureRecognizerSubclass
  open func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { true }
  open func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { true }
  open func reset() {}
  open func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {}
  open func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {}
  open func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {}
  open func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {}
}
@preconcurrency @MainActor open class UISwipeGestureRecognizer: UIGestureRecognizer {
  public struct Direction: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt){self.rawValue=rawValue}; public static let right = Direction(rawValue: 1); public static let left = Direction(rawValue: 2); public static let up = Direction(rawValue: 4); public static let down = Direction(rawValue: 8) }
  open var direction: Direction = .right; open var numberOfTouchesRequired = 1 }
@preconcurrency @MainActor open class UITapGestureRecognizer: UIGestureRecognizer { open var numberOfTapsRequired = 1; open var numberOfTouchesRequired = 1 }
@preconcurrency @MainActor open class UIPanGestureRecognizer: UIGestureRecognizer { open func translation(in view: UIView?) -> CGPoint { .zero } }
@preconcurrency @MainActor open class UILongPressGestureRecognizer: UIGestureRecognizer { open var minimumPressDuration: TimeInterval = 0.5 }
public struct UISceneActivationState: Equatable {}
@preconcurrency @MainActor open class UIScene: UIResponder {
    public enum ActivationState: Int { case unattached = -1, foregroundActive, foregroundInactive, background }
    open var session: UISceneSession { UISceneSession() }; open var activationState: ActivationState { .unattached }; open var delegate: (any NSObjectProtocol)?
}
@preconcurrency @MainActor open class UISceneSession: NSObject {
    public struct Role: RawRepresentable, Hashable, Sendable { public var rawValue: String; public init(rawValue: String) { self.rawValue = rawValue }
        public static let windowApplication = Role(rawValue: "a"); public static let windowExternalDisplayNonInteractive = Role(rawValue: "b") }
    open var role: Role { .windowApplication }
}
@preconcurrency @MainActor open class UIWindowScene: UIScene { open var windows: [UIWindow] { [] }; open var screen: UIScreen { UIScreen() } }
@preconcurrency @MainActor open class UIScreen: NSObject { open var bounds: CGRect { .zero }; open var nativeBounds: CGRect { .zero }; open var scale: CGFloat { 0 }; open var nativeScale: CGFloat { 0 }; open class var main: UIScreen { UIScreen() }; open var maximumFramesPerSecond: Int { 0 } }
open class UIPasteboard: NSObject { open class var general: UIPasteboard { UIPasteboard() }; open var string: String?; open var strings: [String]?; open var url: URL?; open var urls: [URL]?; open var hasStrings: Bool { false }; open var hasURLs: Bool { false } }
public enum UIUserInterfaceStyle: Int { case unspecified, light, dark }
public enum UIUserInterfaceSizeClass: Int { case unspecified, compact, regular }
public enum UIUserInterfaceIdiom: Int { case unspecified, phone, pad, tv, carPlay, mac, vision }
@preconcurrency @MainActor open class UITraitCollection: NSObject { open var userInterfaceStyle: UIUserInterfaceStyle { .dark }; open var horizontalSizeClass: UIUserInterfaceSizeClass { .compact }; open var verticalSizeClass: UIUserInterfaceSizeClass { .compact }; open var userInterfaceIdiom: UIUserInterfaceIdiom { .phone }; open var displayScale: CGFloat { 0 } }
@preconcurrency @MainActor open class UIDevice: NSObject { open class var current: UIDevice { UIDevice() }; open var userInterfaceIdiom: UIUserInterfaceIdiom { .phone }; open var model: String { "" }; open var systemVersion: String { "" } }
@preconcurrency @MainActor open class UIApplication: UIResponder { public enum State: Int { case active, inactive, background }; open class var shared: UIApplication { UIApplication() }; open var applicationState: State { .active }; open var connectedScenes: Set<UIScene> { [] }; open var windows: [UIWindow] { [] }; open var delegate: (any UIApplicationDelegate)? }
@preconcurrency @MainActor public protocol UIApplicationDelegate: NSObjectProtocol {}
public struct NSLayoutConstraintStub {}
@preconcurrency @MainActor open class UIView: UIResponder {
  public enum ContentMode: Int { case scaleToFill, scaleAspectFit, scaleAspectFill, redraw, center, top, bottom }
  public struct AutoresizingMask: OptionSet { public let rawValue: UInt; public init(rawValue: UInt){self.rawValue=rawValue}; public static let flexibleWidth = AutoresizingMask(rawValue: 1); public static let flexibleHeight = AutoresizingMask(rawValue: 2) }
  public init(frame: CGRect) {}; public required init?(coder: NSCoder) {}; public convenience override init() { self.init(frame: .zero) }
  open var frame = CGRect.zero; open var bounds = CGRect.zero; open var center = CGPoint.zero; open var transform = CGAffineTransform.identity; open var isHidden = false; open var alpha: CGFloat = 1; open var tag = 0; open var isUserInteractionEnabled = true; open var isMultipleTouchEnabled = false; open var clipsToBounds = false; open var backgroundColor: UIColor?; open var contentMode: ContentMode = .scaleToFill; open var autoresizingMask: AutoresizingMask = []
  open var superview: UIView? { nil }; open var subviews: [UIView] { [] }; open var window: UIWindow? { nil }; open var layer: CALayer { CALayer() }; open var traitCollection: UITraitCollection { UITraitCollection() }; open var safeAreaInsets: UIEdgeInsets { .zero }; open var gestureRecognizers: [UIGestureRecognizer]?; open var intrinsicContentSize: CGSize { .zero }; open var translatesAutoresizingMaskIntoConstraints = true; open class var layerClass: AnyClass { CALayer.self }
  open func addSubview(_ v: UIView) {}; open func insertSubview(_ v: UIView, at i: Int) {}; open func insertSubview(_ v: UIView, belowSubview b: UIView) {}; open func insertSubview(_ v: UIView, aboveSubview b: UIView) {}; open func bringSubviewToFront(_ v: UIView) {}; open func sendSubviewToBack(_ v: UIView) {}; open func removeFromSuperview() {}; open func setNeedsLayout() {}; open func layoutIfNeeded() {}; open func layoutSubviews() {}; open func setNeedsDisplay() {}; open func didMoveToWindow() {}; open func didMoveToSuperview() {}; open func addGestureRecognizer(_ g: UIGestureRecognizer) {}; open func removeGestureRecognizer(_ g: UIGestureRecognizer) {}; open func convert(_ p: CGPoint, to v: UIView?) -> CGPoint { p }; open func convert(_ p: CGPoint, from v: UIView?) -> CGPoint { p }; open func convert(_ p: CGRect, to v: UIView?) -> CGRect { p }; open func convert(_ p: CGRect, from v: UIView?) -> CGRect { p }; open func hitTest(_ p: CGPoint, with e: UIEvent?) -> UIView? { nil }; open func point(inside p: CGPoint, with e: UIEvent?) -> Bool { false }; open func draw(_ r: CGRect) {}; open func sizeToFit() {}; open func traitCollectionDidChange(_ p: UITraitCollection?) {}
  public struct AnimationOptions: OptionSet { public let rawValue: UInt; public init(rawValue: UInt){self.rawValue=rawValue} }
  open class func animate(withDuration d: TimeInterval, delay: TimeInterval = 0, options: AnimationOptions = [], animations: @escaping () -> Void, completion: ((Bool) -> Void)? = nil) {}
  open class func performWithoutAnimation(_ a: () -> Void) {}
}
@preconcurrency @MainActor open class UIWindow: UIView { public init(windowScene: UIWindowScene) { super.init(frame: .zero) }; public required init?(coder: NSCoder) { nil }; public override init(frame: CGRect) { super.init(frame: frame) }; open var windowScene: UIWindowScene?; open var rootViewController: UIViewController?; open var screen = UIScreen(); open var isKeyWindow: Bool { false } }
@preconcurrency @MainActor open class UIViewController: UIResponder {
  public init(nibName: String?, bundle: Bundle?) {}; public required init?(coder: NSCoder) {}; public convenience override init() { self.init(nibName: nil, bundle: nil) }
  open var view: UIView! = UIView(); open var title: String?; open var presentedViewController: UIViewController? { nil }; open var presentingViewController: UIViewController? { nil }; open var traitCollection: UITraitCollection { UITraitCollection() }; open var parent: UIViewController? { nil }; open var children: [UIViewController] { [] }; open var isViewLoaded: Bool { true }; open var navigationController: UINavigationController? { nil }
  open func viewDidLoad() {}; open func viewWillAppear(_ a: Bool) {}; open func viewDidAppear(_ a: Bool) {}; open func viewWillDisappear(_ a: Bool) {}; open func viewDidDisappear(_ a: Bool) {}; open func viewDidLayoutSubviews() {}; open func viewWillLayoutSubviews() {}; open func loadView() {}; open func viewWillTransition(to s: CGSize, with c: Any) {}
  open var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { [] }; open var prefersStatusBarHidden: Bool { false }; open var prefersHomeIndicatorAutoHidden: Bool { false }; open var shouldAutorotate: Bool { true }
  open func present(_ v: UIViewController, animated: Bool, completion: (() -> Void)? = nil) {}; open func dismiss(animated: Bool, completion: (() -> Void)? = nil) {}; open func addChild(_ c: UIViewController) {}; open func didMove(toParent: UIViewController?) {}; open func removeFromParent() {}
}
@preconcurrency @MainActor open class UINavigationController: UIViewController {}
open class UIColor: NSObject, @unchecked Sendable { public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {}; public init(white: CGFloat, alpha: CGFloat) {}; public class var white: UIColor { .init(white: 1, alpha: 1) }; public class var black: UIColor { .white }; public class var clear: UIColor { .white }; public class var red: UIColor { .white }; open func withAlphaComponent(_ a: CGFloat) -> UIColor { self }; open var cgColor: CGColor { NSObject() } }
open class UIFont: NSObject, @unchecked Sendable { public struct Weight: Sendable { public static let semibold = Weight(); public static let bold = Weight(); public static let medium = Weight(); public static let regular = Weight() }; open class func systemFont(ofSize: CGFloat, weight: Weight = .regular) -> UIFont { UIFont() }; open class func monospacedDigitSystemFont(ofSize: CGFloat, weight: Weight) -> UIFont { UIFont() } }
open class UIImage: NSObject, @unchecked Sendable { public init?(named: String) {}; public init?(data: Data) {}; public init?(contentsOfFile: String) {}; public init?(systemName: String) {}; open var size: CGSize { .zero }; open var scale: CGFloat { 1 }; open var cgImage: CGImage? { nil }; open func pngData() -> Data? { nil }; open func jpegData(compressionQuality: CGFloat) -> Data? { nil }; @available(iOS 15, *) open func preparingForDisplay() -> UIImage? { nil }; public enum RenderingMode: Int { case automatic, alwaysOriginal, alwaysTemplate }; open func withRenderingMode(_ m: RenderingMode) -> UIImage { self }; open func withTintColor(_ c: UIColor) -> UIImage { self } }
@preconcurrency @MainActor open class UIImageView: UIView { public init(image: UIImage?) { super.init(frame: .zero) }; public override init(frame: CGRect) { super.init(frame: frame) }; public required init?(coder: NSCoder) { nil }; open var image: UIImage?; open var isHighlighted = false }
public enum NSTextAlignment: Int { case left, center, right, justified, natural }
@preconcurrency @MainActor open class UILabel: UIView { open var text: String?; open var font: UIFont!; open var textColor: UIColor!; open var textAlignment: NSTextAlignment = .left; open var numberOfLines = 1; open var attributedText: NSAttributedString?; open func textRect(forBounds b: CGRect, limitedToNumberOfLines n: Int) -> CGRect { b }; open func drawText(in r: CGRect) {} }
@preconcurrency @MainActor open class UIControl: UIView { public struct State: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt){self.rawValue=rawValue}; public static let normal = State([]) }; public struct Event: OptionSet { public let rawValue: UInt; public init(rawValue: UInt){self.rawValue=rawValue}; public static let touchUpInside = Event(rawValue: 1); public static let valueChanged = Event(rawValue: 2) }; open var isEnabled = true; open var isSelected = false; open var isHighlighted = false }
@preconcurrency @MainActor open class UIButton: UIControl { open func setImage(_ i: UIImage?, for s: State) {}; open func setTitle(_ i: String?, for s: State) {} }
@preconcurrency @MainActor open class UIScrollView: UIView { open func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {}; open var contentOffset = CGPoint.zero; open var contentSize = CGSize.zero; open var contentInset = UIEdgeInsets.zero }
@preconcurrency @MainActor open class UICollectionReusableView: UIView {}
@preconcurrency @MainActor open class UICollectionViewCell: UICollectionReusableView { open var contentView: UIView { self } }
@preconcurrency @MainActor open class UIVisualEffectView: UIView {}
@preconcurrency @MainActor open class UIStackView: UIView {}
@preconcurrency @MainActor open class UISwitch: UIControl { open var isOn = false }
@preconcurrency @MainActor open class UITextField: UIControl {}
@preconcurrency @MainActor open class UITextView: UIScrollView {}
@preconcurrency @MainActor open class UIFeedbackGenerator: NSObject { open func prepare(){} }
@preconcurrency @MainActor open class UIImpactFeedbackGenerator: UIFeedbackGenerator { public enum FeedbackStyle: Int { case light, medium, heavy, soft, rigid }; public init(style: FeedbackStyle) {} ; open func impactOccurred() {} }
public struct UIInterfaceOrientationMask: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt){self.rawValue=rawValue}; public static let all = UIInterfaceOrientationMask(rawValue: 1); public static let landscape = UIInterfaceOrientationMask(rawValue: 2); public static let portrait = UIInterfaceOrientationMask(rawValue: 4) }
public enum UIInterfaceOrientation: Int { case unknown, portrait, portraitUpsideDown, landscapeLeft, landscapeRight }
public extension UIScene { static let willConnectNotification = Notification.Name("a"); static let didDisconnectNotification = Notification.Name("b") }
public extension UIApplication { static let didBecomeActiveNotification = Notification.Name("c"); static let willResignActiveNotification = Notification.Name("d"); static let didEnterBackgroundNotification = Notification.Name("e"); static let willEnterForegroundNotification = Notification.Name("f"); static let didReceiveMemoryWarningNotification = Notification.Name("g") }
public extension UIImage { enum SymbolWeight: Int, Sendable { case unspecified, ultraLight, thin, light, regular, medium, semibold, bold, heavy, black } }
public extension IndexPath { var row: Int { self[1] }; var item: Int { self[1] }; var section: Int { self[0] }; init(row: Int, section: Int) { self.init(indexes: [section, row]) }; init(item: Int, section: Int) { self.init(indexes: [section, item]) } }
public struct NSDirectionalEdgeInsets { public init(top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat) {}; public static let zero = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0) }
public extension NSAttributedString.Key { static let font = NSAttributedString.Key("f"); static let foregroundColor = NSAttributedString.Key("c"); static let paragraphStyle = NSAttributedString.Key("p") }
public enum NSLineBreakMode: Int { case byWordWrapping, byCharWrapping, byClipping, byTruncatingHead, byTruncatingTail, byTruncatingMiddle }
open class NSParagraphStyle: NSObject {}
open class NSMutableParagraphStyle: NSParagraphStyle { open var lineSpacing: CGFloat = 0; open var alignment: NSTextAlignment = .left; open var lineBreakMode: NSLineBreakMode = .byWordWrapping }
public extension UILabel { var lineBreakMode: NSLineBreakMode { get { .byClipping } set {} } }
open class NSLayoutConstraint: NSObject { open var constant: CGFloat = 0; open var isActive = false; open class func activate(_ c: [NSLayoutConstraint]) {} ; open class func deactivate(_ c: [NSLayoutConstraint]) {} }
open class NSLayoutAnchor0: NSObject { open func constraint(equalTo a: NSLayoutAnchor0, constant: CGFloat = 0) -> NSLayoutConstraint { NSLayoutConstraint() }; open func constraint(equalToConstant: CGFloat) -> NSLayoutConstraint { NSLayoutConstraint() } }
@preconcurrency @MainActor open class UILayoutGuide: NSObject { open var layoutFrame: CGRect { .zero }; open var topAnchor: NSLayoutAnchor0 { NSLayoutAnchor0() }; open var bottomAnchor: NSLayoutAnchor0 { NSLayoutAnchor0() }; open var leadingAnchor: NSLayoutAnchor0 { NSLayoutAnchor0() }; open var trailingAnchor: NSLayoutAnchor0 { NSLayoutAnchor0() }; open var widthAnchor: NSLayoutAnchor0 { NSLayoutAnchor0() }; open var heightAnchor: NSLayoutAnchor0 { NSLayoutAnchor0() } }
public extension UIView { var safeAreaLayoutGuide: UILayoutGuide { UILayoutGuide() }; var topAnchor: NSLayoutAnchor0 { NSLayoutAnchor0() }; var bottomAnchor: NSLayoutAnchor0 { NSLayoutAnchor0() }; var leadingAnchor: NSLayoutAnchor0 { NSLayoutAnchor0() }; var trailingAnchor: NSLayoutAnchor0 { NSLayoutAnchor0() }; var widthAnchor: NSLayoutAnchor0 { NSLayoutAnchor0() }; var heightAnchor: NSLayoutAnchor0 { NSLayoutAnchor0() }; func addLayoutGuide(_ g: UILayoutGuide) {}; static var noIntrinsicMetric: CGFloat { -1 } }
@preconcurrency @MainActor open class UICollectionViewLayout: NSObject { open func invalidateLayout() {} }
@preconcurrency @MainActor open class UICollectionViewFlowLayout: UICollectionViewLayout {}
@preconcurrency @MainActor public protocol UICollectionViewDelegate: NSObjectProtocol {}
@preconcurrency @MainActor public protocol UICollectionViewDelegateFlowLayout: UICollectionViewDelegate {}
@preconcurrency @MainActor public protocol UICollectionViewDataSource: NSObjectProtocol {}
@preconcurrency @MainActor public protocol UITableViewDelegate: NSObjectProtocol {}
@preconcurrency @MainActor public protocol UITableViewDataSource: NSObjectProtocol {}
@preconcurrency @MainActor open class UICollectionView: UIScrollView {
  public struct ScrollPosition: OptionSet { public let rawValue: UInt; public init(rawValue: UInt){self.rawValue=rawValue}; public static let top = ScrollPosition(rawValue: 1); public static let centeredVertically = ScrollPosition(rawValue: 2); public static let centeredHorizontally = ScrollPosition(rawValue: 8) }
  public init(frame: CGRect, collectionViewLayout: UICollectionViewLayout) { super.init(frame: frame) }; public required init?(coder: NSCoder) { nil }
  open weak var delegate: (any UICollectionViewDelegate)?; open weak var dataSource: (any UICollectionViewDataSource)?; open var collectionViewLayout = UICollectionViewLayout(); open var allowsMultipleSelection = false; open var allowsSelection = true; open var backgroundView: UIView?; open var indexPathsForSelectedItems: [IndexPath]? { nil }; open var indexPathsForVisibleItems: [IndexPath] { [] }; open var numberOfSections: Int { 0 }; open var visibleCells: [UICollectionViewCell] { [] }
  open func reloadData() {}; open func reloadItems(at i: [IndexPath]) {}; open func reloadSections(_ s: IndexSet) {}; open func deleteItems(at i: [IndexPath]) {}; open func insertItems(at i: [IndexPath]) {}; open func performBatchUpdates(_ u: (() -> Void)?, completion: ((Bool) -> Void)? = nil) {}; open func selectItem(at i: IndexPath?, animated: Bool, scrollPosition: ScrollPosition) {}; open func deselectItem(at i: IndexPath, animated: Bool) {}; open func cellForItem(at i: IndexPath) -> UICollectionViewCell? { nil }; open func numberOfItems(inSection s: Int) -> Int { 0 }; open func scrollToItem(at i: IndexPath, at p: ScrollPosition, animated: Bool) {}; open func indexPath(for c: UICollectionViewCell) -> IndexPath? { nil }; open func indexPathForItem(at p: CGPoint) -> IndexPath? { nil } }
@preconcurrency @MainActor open class UITableView: UIScrollView { open func reloadData() {} }
open class UIAlertAction: NSObject { public enum Style: Int { case `default`, cancel, destructive }; public init(title: String?, style: Style, handler: ((UIAlertAction) -> Void)? = nil) {} }
@preconcurrency @MainActor open class UIAlertController: UIViewController { public enum Style: Int { case actionSheet, alert }; public init(title: String?, message: String?, preferredStyle: Style) { super.init(nibName: nil, bundle: nil) }; public required init?(coder: NSCoder) { nil }; open func addAction(_ a: UIAlertAction) {} }
public extension UIViewController { func setNeedsUpdateOfScreenEdgesDeferringSystemGestures() {}; func setNeedsUpdateOfSupportedInterfaceOrientations() {}; func setNeedsStatusBarAppearanceUpdate() {}; var modalPresentationStyle: Int { get { 0 } set {} } }

@preconcurrency @MainActor open class UISelectionFeedbackGenerator: NSObject { public override init() {}; open func prepare() {}; open func selectionChanged() {} }
