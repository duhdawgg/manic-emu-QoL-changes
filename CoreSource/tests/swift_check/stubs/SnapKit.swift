@_exported import UIKit
@dynamicMemberLookup public final class ConstraintMaker {
    public subscript(dynamicMember n: String) -> ConstraintMaker { self }
    @discardableResult public func equalTo(_ o: Any?) -> ConstraintMaker { self }
    @discardableResult public func lessThanOrEqualTo(_ o: Any?) -> ConstraintMaker { self }
    @discardableResult public func greaterThanOrEqualTo(_ o: Any?) -> ConstraintMaker { self }
    @discardableResult public func equalToSuperview() -> ConstraintMaker { self }
    @discardableResult public func offset(_ o: Any) -> ConstraintMaker { self }
    @discardableResult public func inset(_ o: Any) -> ConstraintMaker { self }
    @discardableResult public func multipliedBy(_ o: Any) -> ConstraintMaker { self }
    @discardableResult public func dividedBy(_ o: Any) -> ConstraintMaker { self }
    @discardableResult public func priority(_ o: Any) -> ConstraintMaker { self }
    @discardableResult public func labeled(_ o: String) -> ConstraintMaker { self }
}
@dynamicMemberLookup public struct ConstraintViewDSL {
    public subscript(dynamicMember n: String) -> ConstraintMaker { ConstraintMaker() }
    public func makeConstraints(_ c: (ConstraintMaker) -> Void) {}
    public func remakeConstraints(_ c: (ConstraintMaker) -> Void) {}
    public func updateConstraints(_ c: (ConstraintMaker) -> Void) {}
    public func removeConstraints() {}
}
public extension UIView { var snp: ConstraintViewDSL { ConstraintViewDSL() } }
public extension UILayoutGuide { var snp: ConstraintViewDSL { ConstraintViewDSL() } }
