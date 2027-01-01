@_exported import Foundation
public struct Selector: Hashable, ExpressibleByStringLiteral, Sendable { public init(_ s: String) {}; public init(stringLiteral s: String) {} }
public enum objc_AssociationPolicy { case OBJC_ASSOCIATION_RETAIN_NONATOMIC, OBJC_ASSOCIATION_ASSIGN, OBJC_ASSOCIATION_COPY_NONATOMIC, OBJC_ASSOCIATION_RETAIN }
public func objc_getAssociatedObject(_ o: Any, _ k: UnsafeRawPointer) -> Any? { nil }
public func objc_setAssociatedObject(_ o: Any, _ k: UnsafeRawPointer, _ v: Any?, _ p: objc_AssociationPolicy) {}
public func autoreleasepool<R>(invoking b: () throws -> R) rethrows -> R { try b() }
