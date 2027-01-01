// What the app gets from elsewhere: R (made by rswift), and LibretroCore (Objective-C). Any name goes.
import Foundation
import UIKit
@dynamicCallable struct RText { func dynamicallyCall(withKeywordArguments a: KeyValuePairs<String, Any>) -> String { "" } }
@dynamicCallable struct RImage { func dynamicallyCall(withKeywordArguments a: KeyValuePairs<String, Any>) -> UIImage? { nil } }
@dynamicMemberLookup struct RTexts { subscript(dynamicMember n: String) -> RText { RText() } }
struct RStrings { var localizable: RTexts { RTexts() } }
@dynamicMemberLookup struct RImages { subscript(dynamicMember n: String) -> RImage { RImage() } }
struct _R { var string: RStrings { RStrings() }; var image: RImages { RImages() } }
let R = _R()
@dynamicCallable struct AnyMethod {
    func dynamicallyCall(withKeywordArguments a: KeyValuePairs<String, Any?>) {}
    func dynamicallyCall<T>(withKeywordArguments a: KeyValuePairs<String, Any?>) -> T { fatalError() }
}
@dynamicMemberLookup class LibretroCore: NSObject {
    static func sharedInstance() -> LibretroCore { LibretroCore() }
    subscript(dynamicMember n: String) -> AnyMethod { AnyMethod() }
    static subscript(dynamicMember n: String) -> AnyMethod { AnyMethod() }
}
