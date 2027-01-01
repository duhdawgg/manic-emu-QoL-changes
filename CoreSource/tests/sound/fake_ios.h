/* Just enough of Apple's sound headers for coreaudio.c and coreaudio_mic.m to compile on Linux. What the functions do is
 * in the tests (mic_test.c, sound_test.c). Only the names and values the two files use. */
#ifndef FAKE_IOS_H
#define FAKE_IOS_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define TARGET_OS_IPHONE 1
#define TARGET_OS_IOS 1
#define MAC_OS_X_VERSION_10_12 101200
#define MAC_OS_X_VERSION_MAX_ALLOWED 101200

typedef int32_t OSStatus;
typedef uint32_t UInt32;
typedef double Float64;
typedef UInt32 AudioUnitRenderActionFlags;

typedef struct { Float64 mSampleRate; UInt32 mFormatID, mFormatFlags, mBytesPerPacket, mFramesPerPacket, mBytesPerFrame,
                 mChannelsPerFrame, mBitsPerChannel, mReserved; } AudioStreamBasicDescription;
typedef struct { UInt32 mNumberChannels, mDataByteSize; void *mData; } AudioBuffer;
typedef struct { UInt32 mNumberBuffers; AudioBuffer mBuffers[1]; } AudioBufferList;
typedef struct { Float64 mSampleTime; } AudioTimeStamp;
typedef struct { UInt32 componentType, componentSubType, componentManufacturer, componentFlags, componentFlagsMask; }
      AudioComponentDescription;
typedef const struct fake_component *AudioComponent;
typedef struct fake_unit *AudioUnit;
typedef AudioUnit AudioComponentInstance;
typedef OSStatus (*AURenderCallback)(void *, AudioUnitRenderActionFlags *, const AudioTimeStamp *, UInt32, UInt32,
      AudioBufferList *);
typedef struct { AURenderCallback inputProc; void *inputProcRefCon; } AURenderCallbackStruct;

enum { noErr = 0, kAudio_ParamError = -50, kAudio_MemFullError = -108 };
enum { kAudioFormatLinearPCM = 1, kAudioFormatFlagIsFloat = 1, kAudioFormatFlagIsBigEndian = 2,
       kAudioFormatFlagIsSignedInteger = 4, kAudioFormatFlagIsPacked = 8 };
enum { kAudioUnitType_Output = 1, kAudioUnitSubType_RemoteIO = 2, kAudioUnitManufacturer_Apple = 3 };
enum { kAudioUnitScope_Global = 0, kAudioUnitScope_Input = 1, kAudioUnitScope_Output = 2 };
enum { kAudioUnitProperty_StreamFormat = 8, kAudioUnitProperty_SetRenderCallback = 23,
       kAudioOutputUnitProperty_EnableIO = 2003, kAudioOutputUnitProperty_SetInputCallback = 2005 };
enum { kAudioUnitRenderAction_OutputIsSilence = 1 << 4 };

AudioComponent AudioComponentFindNext(AudioComponent after, const AudioComponentDescription *what);
OSStatus AudioComponentInstanceNew(AudioComponent component, AudioComponentInstance *unit);
OSStatus AudioComponentInstanceDispose(AudioComponentInstance unit);
OSStatus AudioUnitSetProperty(AudioUnit unit, UInt32 id, UInt32 scope, UInt32 bus, const void *data, UInt32 size);
OSStatus AudioUnitGetProperty(AudioUnit unit, UInt32 id, UInt32 scope, UInt32 bus, void *data, UInt32 *size);
OSStatus AudioUnitInitialize(AudioUnit unit);
OSStatus AudioUnitUninitialize(AudioUnit unit);
OSStatus AudioOutputUnitStart(AudioUnit unit);
OSStatus AudioOutputUnitStop(AudioUnit unit);
OSStatus AudioUnitRender(AudioUnit unit, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus,
      UInt32 frames, AudioBufferList *data);

/* AVAudioSession's options, with Apple's values (AVAudioSessionTypes.h) */
enum { AVAudioSessionCategoryOptionMixWithOthers = 0x1, AVAudioSessionCategoryOptionDuckOthers = 0x2,
       AVAudioSessionCategoryOptionDefaultToSpeaker = 0x8, AVAudioSessionCategoryOptionAllowBluetoothA2DP = 0x20,
       AVAudioSessionCategoryOptionAllowAirPlay = 0x40 };
typedef unsigned long AVAudioSessionCategoryOptions;

#ifdef __OBJC__
/* for the type check of the real file (clang -fsyntax-only) */
typedef signed char FakeBOOL;
#define BOOL FakeBOOL
#define nil NULL
__attribute__((objc_root_class)) @interface NSObject @end
@interface NSString : NSObject
- (BOOL)isEqualToString:(NSString *)other;
- (const char *)UTF8String;
@end
@interface NSError : NSObject
- (NSString *)localizedDescription;
@end
extern NSString *const AVAudioSessionCategoryPlayAndRecord, *const AVAudioSessionCategoryPlayback, *const AVAudioSessionCategoryAmbient;
@interface AVAudioSession : NSObject
+ (AVAudioSession *)sharedInstance;
- (BOOL)setCategory:(NSString *)category withOptions:(AVAudioSessionCategoryOptions)options error:(NSError **)error;
- (BOOL)setPreferredSampleRate:(double)rate error:(NSError **)error;
@property(readonly) double sampleRate;
@property(readonly) NSString *category;
@end
#else
/* for the test: run.sh turns the file's few Objective-C calls into these */
#define nil NULL
#define AVAudioSessionCategoryPlayAndRecord "PlayAndRecord"
#define AVAudioSessionCategoryPlayback "Playback"
#define AVAudioSessionCategoryAmbient "Ambient"
typedef struct { int code; } NSError;
bool ios_set_category(const char *category, AVAudioSessionCategoryOptions options, NSError **error);
bool ios_set_rate(double rate, NSError **error);
double ios_rate(void);
bool ios_category_is(const char *category);
const char *ios_error_text(NSError *error);
#endif
#endif
