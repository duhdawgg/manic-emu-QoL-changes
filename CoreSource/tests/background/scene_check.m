/* Type check of ui_cocoatouch.m's manic_app_in_background (run.sh takes it from there; clang -fsyntax-only).
 * The names are the ones on Apple's documentation pages (UIScene, UISceneSession). */
#import <stdbool.h>
#import "manic_background.h"
@interface NSObject + (id)alloc; @end
@interface NSString : NSObject - (signed char)isEqualToString:(NSString *)other; @end
typedef struct { unsigned long state; id __unsafe_unretained *items; unsigned long *changes; unsigned long extra[5]; } NSFastEnumerationState;
@interface NSSet<__covariant T> : NSObject
- (unsigned long)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id __unsafe_unretained [])objects count:(unsigned long)count;
@end
typedef NSString *UISceneSessionRole;
extern UISceneSessionRole const UIWindowSceneSessionRoleApplication;
typedef enum : long {
   UISceneActivationStateUnattached = -1, UISceneActivationStateForegroundActive, UISceneActivationStateForegroundInactive, UISceneActivationStateBackground
} UISceneActivationState;
@interface UISceneSession : NSObject @property(nonatomic, readonly) UISceneSessionRole role; @end
@interface UIScene : NSObject
@property(nonatomic, readonly) UISceneSession *session;
@property(nonatomic, readonly) UISceneActivationState activationState;
@end
@interface UIApplication : NSObject
@property(class, nonatomic, readonly) UIApplication *sharedApplication;
@property(nonatomic, readonly) NSSet<UIScene *> *connectedScenes;
@end
#include "scene.inc"
