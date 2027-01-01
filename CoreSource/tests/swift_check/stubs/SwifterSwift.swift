@_exported import UIKit
public extension DispatchQueue { func asyncAfter(delay: Double, execute work: @escaping () -> Void) {} }
public extension Dictionary { func jsonData(prettify: Bool = false) -> Data? { nil }; func jsonString(prettify: Bool = false) -> String? { nil } }
public extension UIColor { convenience init?(hexString: String, transparency: CGFloat = 1) { self.init(white: 0, alpha: 0) }; func darken(by: CGFloat = 0.2) -> UIColor { self }; func lighten(by: CGFloat = 0.2) -> UIColor { self } }
public extension UIImage { func cropped(to r: CGRect) -> UIImage { self }; func scaled(toWidth: CGFloat, opaque: Bool = false) -> UIImage? { self }; func scaled(toHeight: CGFloat, opaque: Bool = false) -> UIImage? { self } }
public extension UIView { var layerCornerRadius: CGFloat { get { 0 } set {} }; var size: CGSize { get { .zero } set {} }; var width: CGFloat { get { 0 } set {} }; var height: CGFloat { get { 0 } set {} }; func addSubviews(_ v: [UIView]) {}; func removeSubviews() {} }
public extension String { func cgFloat(locale: Locale = .current) -> CGFloat? { nil } }
