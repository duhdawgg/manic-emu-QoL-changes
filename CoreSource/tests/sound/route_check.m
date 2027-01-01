/* Type check of ui_cocoatouch.m's handleAudioSessionRouteChange (run.sh takes it from there; clang -fsyntax-only) */
#include "fake_ios.h"
typedef struct { unsigned long state; id __unsafe_unretained *items; unsigned long *changes; unsigned long extra[5]; } NSFastEnumerationState;
@interface NSArray<__covariant T> : NSObject
- (unsigned long)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id __unsafe_unretained [])objects count:(unsigned long)count;
@end
@interface NSNotification : NSObject @end
@interface AVAudioSessionPortDescription : NSObject
@property(readonly) NSString *portType;
@end
@interface AVAudioSessionRouteDescription : NSObject
@property(readonly) NSArray<AVAudioSessionPortDescription *> *outputs;
@end
typedef enum { AVAudioSessionPortOverrideNone = 0, AVAudioSessionPortOverrideSpeaker = 0x73706b72 } AVAudioSessionPortOverride;
@interface AVAudioSession (Route)
@property(readonly) AVAudioSessionRouteDescription *currentRoute;
- (BOOL)overrideOutputAudioPort:(AVAudioSessionPortOverride)port error:(NSError **)error;
@end
extern NSString *const AVAudioSessionPortBuiltInReceiver;
typedef struct dispatch_queue *dispatch_queue_t;
dispatch_queue_t dispatch_get_main_queue(void);
void dispatch_async(dispatch_queue_t queue, void (^block)(void));
void RARCH_WARN(const char *text, ...) __attribute__((format(printf, 1, 2)));
static BOOL LibretroInitial = false;
@interface Check : NSObject @end
@implementation Check
#include "route.inc"
@end
