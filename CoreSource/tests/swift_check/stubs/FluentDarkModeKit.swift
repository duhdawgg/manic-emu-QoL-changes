@_exported import UIKit
public struct DMNamespace { public static let dm = DMNamespace() }
public extension UIColor { convenience init(_ n: DMNamespace, light: UIColor, dark: UIColor) { self.init(white: 0, alpha: 0) } }
