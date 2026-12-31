#ifndef COCOA_APPLE_PLATFORM_H
#define COCOA_APPLE_PLATFORM_H

extern bool RAIsVoiceOverRunning(void);

#if TARGET_OS_TV
#include "config_file.h"
extern config_file_t *open_userdefaults_config_file(void);
extern void write_userdefaults_config_file(void);
extern void update_topshelf(void);
#endif

#if TARGET_OS_IOS
extern void ios_show_file_sheet(void);
extern bool ios_running_on_ipad(void);
#endif

#if TARGET_OS_OSX
extern void osx_show_file_sheet(void);
#endif

#ifdef __OBJC__

#import <Foundation/Foundation.h>

#ifdef HAVE_METAL
#import <Metal/Metal.h>
#import <MetalKit/MetalKit.h>
#endif

typedef enum apple_view_type
{
   APPLE_VIEW_TYPE_NONE = 0,
   APPLE_VIEW_TYPE_OPENGL_ES,
   APPLE_VIEW_TYPE_OPENGL,
   APPLE_VIEW_TYPE_VULKAN,
   APPLE_VIEW_TYPE_METAL
} apple_view_type_t;

#if defined(HAVE_COCOA_METAL) && !defined(HAVE_COCOATOUCH)
@interface WindowListener : NSResponder<NSWindowDelegate>
@property (nonatomic) NSWindow* window;
@end
#endif

#if defined(HAVE_COCOA_METAL) || defined(HAVE_COCOATOUCH)
@protocol ApplePlatform

/*! @brief renderView returns the current render view based on the viewType */
@property(readonly) id renderView;
/*! @brief isActive returns true if the application has focus */
@property(readonly) bool hasFocus;
@property(readwrite) apple_view_type_t viewType;

/*! @brief setVideoMode adjusts the video display to the specified mode */
- (void)setVideoMode:(gfx_ctx_mode_t)mode;
/*! @brief setCursorVisible specifies whether the cursor is visible */
- (void)setCursorVisible:(bool)v;
/*! @brief controls whether the screen saver should be disabled and
 * the displays should not sleep.
 */
- (bool)setDisableDisplaySleep:(bool)disable;
#if !defined(HAVE_COCOATOUCH)
- (void)openDocument:(id)sender;
#endif
@end

#endif

#if defined(HAVE_COCOA_METAL) || defined(HAVE_COCOATOUCH)
extern id<ApplePlatform> apple_platform;
#else
extern id apple_platform;
#endif

#if defined(HAVE_COCOATOUCH)
void rarch_start_draw_observer(void);
void rarch_stop_draw_observer(void);

#if defined(HAVE_COCOA_METAL)
@interface MetalLayerView : UIView
@property (nonatomic, readonly) CAMetalLayer *metalLayer;
@end
#endif

#import <UIKit/UIKit.h>

@interface RetroArch_iOS : UINavigationController<ApplePlatform, UIApplicationDelegate,
UINavigationControllerDelegate> {
    UIView *_renderView;
    apple_view_type_t _vt;
}

@property (nonatomic) UIWindow* window;
@property (nonatomic) NSString* documentsDirectory;
@property (nonatomic) int menu_count;
@property (nonatomic) NSDate *bgDate;

+ (RetroArch_iOS*)get;

- (void)showGameView;
- (void)supportOtherAudioSessions;


@property (nonatomic, copy, nullable) NSString *gamePath;
@property (nonatomic, copy, nullable) NSString *corePath;
@property (nonatomic, copy, nullable) NSString *workspace;

- (void)sendEvent:(UIEvent * _Nonnull)event;
- (void)startWithCustomSaveDir:(NSString *_Nullable)customSaveDir;
- (void)pause;
- (BOOL)isPaused;
- (void)resume;
- (void)stop;
- (BOOL)loadGame:(NSString *_Nonnull)gamePath corePath:(NSString *_Nonnull)corePath completion:(void(^ _Nullable)(NSDictionary *_Nullable))completion;
- (void)loadCoreWithoutContent:(NSString *_Nonnull)corePath;
- (void)loadCoreWithoutRunning:(NSString *_Nonnull)corePath;
- (NSArray<id> *_Nullable)getCoreOptions:(NSString *_Nonnull)corePath;
- (NSArray<id> *_Nullable)getCoreOptions:(NSString *_Nonnull)corePath resetOptFile:(BOOL)resetOptFile;
- (void)pressButton:(unsigned)button playerIndex:(unsigned)playerIndex;
- (void)releaseButton:(unsigned)button playerIndex:(unsigned)playerIndex;
- (void)moveStick:(BOOL)isLeft x:(CGFloat)x y:(CGFloat)y playerIndex:(unsigned)playerIndex;
- (void)mute:(BOOL)mute;
- (void)snapshot:(void(^ _Nullable)(UIImage *_Nullable image))completion;
- (BOOL)saveState:(void(^ _Nullable)(NSString *_Nullable path))completion;
- (BOOL)loadState:(NSString *_Nonnull)path;
- (void)fastForward:(float)rate;
- (void)reload;
- (void)reloadByKeepState:(BOOL)keepState;
- (void)updatePSPCheat:(NSString *_Nonnull)cheatCode cheatFilePath:(NSString *_Nonnull)cheatFilePath reloadGame:(BOOL)reloadGame;
- (void)updateCoreConfig:(NSString *_Nonnull)coreName key:(NSString *_Nonnull)key value:(NSString *_Nonnull)value reload:(BOOL)reload;
- (void)updateCoreConfig:(NSString *_Nonnull)coreName configs:(NSDictionary<NSString*, NSString*> *_Nullable)configs reload:(BOOL)reload;
- (void)updateCoreConfig:(NSString *_Nonnull)coreName content:(NSString *_Nullable)content reload:(BOOL)reload;
- (void)updateRunningCoreConfigs:(NSDictionary<NSString*, NSString*> *_Nullable)configs flush:(BOOL)flush;
- (void)updateLibretroConfig:(NSString *_Nonnull)key value:(NSString *_Nonnull)value;
- (void)updateLibretroConfigs:(NSDictionary<NSString*, NSString*> *_Nullable)configs;
- (void)updateRuningLibretroConfigs:(NSDictionary<NSString*, NSString*> *_Nullable)configs;
- (BOOL)setShaderWith:(NSString *_Nullable)path;
/// Applies this display shader (nil: none) right after the next game load, once the new video
/// driver exists. A reload can switch video drivers (e.g. DS between Vulkan and OpenGL), and a
/// driver only takes shaders it can run, so this can't be applied before the reload.
- (void)setShaderAfterNextLoad:(NSString *_Nullable)path;
/// Frames the running game produced per second since the previous call (for an FPS
/// counter: poll it at a steady interval). -1 until there are two samples to compare.
- (double)framesPerSecond;
/// Frames per second in which the game itself drew something new, since the previous call
/// (the FPS counter's game rate; poll it together with framesPerSecond). -1 when unknown or
/// when nothing new was drawn.
- (double)gameFramesPerSecond;
/// Manic QoL: the 120 Hz option for the game about to load, or running (ui_cocoatouch.m,
/// manic_refresh_tick). Call it before each game.
- (void)setHighRefreshRate:(BOOL)enabled;
- (void)setSharperMotion:(BOOL)enabled;
/// Manic QoL: HDR on/off, normal white's brightness and vivid colors while a game runs (ui_cocoatouch.m).
- (void)setHDREnabled:(BOOL)enabled paperWhiteNits:(float)nits vividColors:(BOOL)vivid;
/// The game screen's measured refresh rate (120 or 60), 0 while not known.
- (double)displayRefreshRate;
- (void)appendShader:(NSString *_Nonnull)path prepend:(BOOL)prepend;
- (id _Nullable)loadParameters;
- (void)updateParameterWith:(NSString *_Nonnull)identifier
                      value:(float)value
               changingPath:(NSString *_Nonnull)changingPath;
- (void)addCheatCode:(NSString *_Nonnull)code index:(unsigned)index enable:(BOOL)enable;
- (void)resetCheatCode;
- (void)setRespectSilentMode:(BOOL)respect;
- (NSString * _Nullable)coreConfigValue:(NSString * _Nonnull)coreName key:(NSString * _Nonnull)key;
- (NSString * _Nullable)libretroConfigValue:(NSString * _Nonnull)key;
- (void)setDiskIndex:(unsigned)index delay:(BOOL)delay;
- (void)setDiskIndex2:(unsigned)index;
- (id _Nullable)getDiskInfo;
- (BOOL)insertDisk:(NSString *_Nonnull)path;
- (void)setPSXAnalog:(BOOL)isAnalog;
/// Matches LibretroWiiController. Real Wiimote is not exposed.
- (void)setWiiController:(NSInteger)controllerType;
- (void)setReloadDelay:(double)delay;
- (void)turnOffHardcode;
- (void)resetRetroAchievements;
- (void)setCustomSaveExtension:(NSString *_Nullable)customSaveExtension;
- (void)setEnableRumble:(BOOL)enable;
- (BOOL)getSensorEnable:(int)playerIndex;
- (void)sendTouchEventX:(CGFloat)x y:(CGFloat)y;
- (void)releaseTouchEvent;
- (void)sendMultiTouchEvent:(NSArray<NSDictionary *> *_Nonnull)points;
- (NSString *_Nullable)getCoreConfigs:(NSString *_Nonnull)coreName;
- (void)updateFBNeoCheatCode:(NSArray<NSString *> *_Nonnull)keys enable:(BOOL)enable;
- (void)setFastforwardFrameSkip:(BOOL)frameSkip;
- (void)loadAmiibo:(NSString *_Nonnull)path;
- (BOOL)isSearchingAmiibo;
- (void)setFullScreen:(BOOL)isFullScreen;
- (void)setRewindEnable:(BOOL)enable
            granularity:(unsigned)granularity
           bufferSizeMB:(unsigned)bufferSizeMB
       bufferSizeStepMB:(unsigned)bufferSizeStepMB
                   mute:(BOOL)mute;
- (void)setRewind:(BOOL)rewinding;
- (void)setSlowmotionEnable:(BOOL)enable ratio:(float)ratio;
@end

#else

#import <AppKit/AppKit.h>

#if defined(HAVE_COCOA_METAL)
@interface RetroArch_OSX : NSObject<ApplePlatform, NSApplicationDelegate> {
#elif (defined(__MACH__)  && defined(MAC_OS_X_VERSION_MAX_ALLOWED) && (MAC_OS_X_VERSION_MAX_ALLOWED < 101200))
@interface RetroArch_OSX : NSObject {
#else
@interface RetroArch_OSX : NSObject<NSApplicationDelegate> {
#endif
	NSWindow *_window;
	apple_view_type_t _vt;
	NSView *_renderView;
	id _sleepActivity;
#if defined(HAVE_COCOA_METAL)
	WindowListener *_listener;
#endif
}

@property(nonatomic, retain) NSWindow IBOutlet *window;

@end
#endif

#endif

#endif
