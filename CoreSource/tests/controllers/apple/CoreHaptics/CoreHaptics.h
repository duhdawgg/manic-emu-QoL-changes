/* The parts of Apple's classes that manic_joypad.m uses, written down from Apple's documentation pages (CoreHaptics,
 * Foundation), for a type check on Linux. */
#pragma once
#import <stdbool.h>
#import <stdint.h>
typedef signed char BOOL;
#define YES ((BOOL)1)
#define NO ((BOOL)0)
#define nil ((void *)0)
#define NS_TYPED_ENUM
typedef long NSInteger;
typedef unsigned long NSUInteger;
typedef double NSTimeInterval;
@interface NSObject + (instancetype)alloc; - (instancetype)init; @end
@interface NSError : NSObject @end
@interface NSException : NSObject @end
@interface NSString : NSObject
+ (instancetype)stringWithFormat:(NSString *)format, ...;
@property(readonly) const char *UTF8String;
@end
@interface NSConstantString : NSString { char *c; unsigned int l; } @end
@interface NSArray<__covariant T> : NSObject + (instancetype)arrayWithObjects:(const T __unsafe_unretained [])objects count:(NSUInteger)count; @end
@interface NSMutableArray<T> : NSArray<T> - (void)addObject:(T)object; @end
typedef void (^dispatch_block_t)(void);
typedef struct dispatch_queue_s *dispatch_queue_t;
dispatch_queue_t dispatch_get_main_queue(void);
void dispatch_async(dispatch_queue_t queue, dispatch_block_t block);

typedef NSString *CHHapticEventType NS_TYPED_ENUM;
typedef NSString *CHHapticEventParameterID NS_TYPED_ENUM;
extern CHHapticEventType const CHHapticEventTypeHapticTransient;
extern CHHapticEventParameterID const CHHapticEventParameterIDHapticIntensity;
extern CHHapticEventParameterID const CHHapticEventParameterIDHapticSharpness;
@interface CHHapticEventParameter : NSObject
- (instancetype)initWithParameterID:(CHHapticEventParameterID)parameterID value:(float)value;
@end
@interface CHHapticDynamicParameter : NSObject @end
@interface CHHapticEvent : NSObject
- (instancetype)initWithEventType:(CHHapticEventType)type parameters:(NSArray<CHHapticEventParameter *> *)eventParams relativeTime:(NSTimeInterval)time;
@end
@interface CHHapticPattern : NSObject
- (instancetype)initWithEvents:(NSArray<CHHapticEvent *> *)events parameters:(NSArray<CHHapticDynamicParameter *> *)parameters error:(NSError **)outError;
@end
@protocol CHHapticPatternPlayer
- (BOOL)startAtTime:(NSTimeInterval)time error:(NSError **)outError;
@end
@protocol CHHapticDeviceCapability
@property(readonly) BOOL supportsHaptics;
@end
typedef enum : NSInteger {
   CHHapticEngineStoppedReasonAudioSessionInterrupt = 1, CHHapticEngineStoppedReasonApplicationSuspended = 2, CHHapticEngineStoppedReasonIdleTimeout = 3,
} CHHapticEngineStoppedReason;
typedef void (^CHHapticCompletionHandler)(NSError *error);
typedef void (^CHHapticEngineStoppedHandler)(CHHapticEngineStoppedReason stoppedReason);
typedef void (^CHHapticEngineResetHandler)(void);
@interface CHHapticEngine : NSObject
+ (id<CHHapticDeviceCapability>)capabilitiesForHardware;
- (instancetype)initAndReturnError:(NSError **)error;
- (void)startWithCompletionHandler:(CHHapticCompletionHandler)completionHandler;
- (void)stopWithCompletionHandler:(CHHapticCompletionHandler)completionHandler;
- (id<CHHapticPatternPlayer>)createPlayerWithPattern:(CHHapticPattern *)pattern error:(NSError **)outError;
@property(nonatomic, getter=isAutoShutdownEnabled) BOOL autoShutdownEnabled;
@property(nonatomic, readwrite) BOOL playsHapticsOnly;
@property(atomic, readwrite) CHHapticEngineStoppedHandler stoppedHandler;
@property(atomic, readwrite) CHHapticEngineResetHandler resetHandler;
@end
