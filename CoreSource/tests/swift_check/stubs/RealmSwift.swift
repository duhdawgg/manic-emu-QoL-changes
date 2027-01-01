@_exported import Foundation
open class ObjectBase: NSObject { public var isInvalidated: Bool { false } }
open class RealmObj: ObjectBase { public required override init() {} ; public var realm: Realm? { nil } }
public typealias Object = RealmObj
public protocol PersistableEnum: RawRepresentable, CaseIterable {}
@propertyWrapper public struct Persisted<Value> { var v: Value? = nil; public init() {}; public init(wrappedValue: Value) { v = wrappedValue }; public init(primaryKey: Bool) {}; public init(wrappedValue: Value, primaryKey: Bool) { v = wrappedValue }; public init(wrappedValue: Value, indexed: Bool) { v = wrappedValue }; public init(indexed: Bool) {}; public var wrappedValue: Value { get { v! } set { v = newValue } } }
@dynamicMemberLookup public struct Query<T> { public subscript<V>(dynamicMember k: KeyPath<T, V>) -> Query<V> { Query<V>() } }
public prefix func ! (q: Query<Bool>) -> Query<Bool> { q }
public func == <T>(l: Query<T>, r: T) -> Query<Bool> { Query<Bool>() }
public func != <T>(l: Query<T>, r: T) -> Query<Bool> { Query<Bool>() }
public func && (l: Query<Bool>, r: Query<Bool>) -> Query<Bool> { l }
public func || (l: Query<Bool>, r: Query<Bool>) -> Query<Bool> { l }
public struct NotificationToken0 {}
public class NotificationToken: NSObject { public func invalidate() {} }
public struct Results<Element>: RandomAccessCollection, LazyCollectionProtocol { public var startIndex: Int { 0 }; public var endIndex: Int { 0 }; public subscript(i: Int) -> Element { fatalError() }; public func `where`(_ f: (Query<Element>) -> Query<Bool>) -> Results<Element> { self }; public func sorted(byKeyPath: String, ascending: Bool = true) -> Results<Element> { self }; public func filter(_ p: NSPredicate) -> Results<Element> { self }; public func filter(_ f: String, _ a: Any...) -> Results<Element> { self } }
public final class List<Element>: RandomAccessCollection, RangeReplaceableCollection, MutableCollection { public init() {}; public var startIndex: Int { 0 }; public var endIndex: Int { 0 }; public subscript(i: Int) -> Element { get { fatalError() } set {} }; public func replaceSubrange<C: Collection>(_ r: Range<Int>, with c: C) where C.Element == Element {} }
public final class Realm { public struct Configuration { public init() {} }; public init() throws {}; public var configuration: Configuration { Configuration() }; public func objects<T: RealmObj>(_ t: T.Type) -> Results<T> { Results<T>() }; public func object<T: RealmObj, K>(ofType: T.Type, forPrimaryKey: K) -> T? { nil }; public func write<R>(_ b: () throws -> R) throws -> R { try b() }; public func add(_ o: RealmObj) {}; @discardableResult public func refresh() -> Bool { true }; public func delete(_ o: RealmObj) {} }
