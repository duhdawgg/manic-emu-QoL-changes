/*  RetroArch - A frontend for libretro.
 *  Copyright (C) 2025 - Joseph Mattiello
 *
 *  RetroArch is free software: you can redistribute it and/or modify it under the terms
 *  of the GNU General Public License as published by the Free Software Found-
 *  ation, either version 3 of the License, or (at your option) any later version.
 */

#import <AudioToolbox/AudioToolbox.h>
#import <AVFoundation/AVFoundation.h>
#include "audio/microphone_driver.h"
#include "queues/fifo_queue.h"
#include "verbosity.h"
#include <memory.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdlib.h>

#include "audio/audio_driver.h"
#include "../../verbosity.h"

typedef struct coreaudio_microphone
{
    AudioUnit audio_unit; /// CoreAudio audio unit
    AudioStreamBasicDescription format; /// Audio format
    fifo_buffer_t *sample_buffer; /// Sample buffer
    bool is_running; /// Whether the microphone is running
    bool nonblock; /// Non-blocking mode flag
    int sample_rate; /// Current sample rate
    bool use_float; /// Whether to use float format
    void *render_buffer; /// Reusable buffer for AudioUnitRender
    size_t render_buffer_size; /// Size of render buffer
    bool render_failed; /// Manic QoL: the last render failed (logged once, not for every callback)
} coreaudio_microphone_t;

#if TARGET_OS_IPHONE
/// Manic QoL: the sound session a microphone needs. The options are joined with | now: with || (as it was) only
/// MixWithOthers was left, and Bluetooth headphones dropped out. DefaultToSpeaker, the fourth one, isn't used: one of
/// Apple's pages says it also wins over headphones. handleAudioSessionRouteChange (ui_cocoatouch.m) does that part.
static bool coreaudio_microphone_set_category(void)
{
    NSError *error = nil;
    AVAudioSessionCategoryOptions options = AVAudioSessionCategoryOptionMixWithOthers |
                                            AVAudioSessionCategoryOptionAllowBluetoothA2DP |
                                            AVAudioSessionCategoryOptionAllowAirPlay;
    if ([[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayAndRecord withOptions:options error:&error])
        return true;
    RARCH_ERR("[CoreAudio]: Failed to set audio session category: %s\n", [[error localizedDescription] UTF8String]);
    return false;
}
#endif

/// Callback for receiving audio samples
static OSStatus coreaudio_input_callback(
    void *inRefCon,
    AudioUnitRenderActionFlags *ioActionFlags,
    const AudioTimeStamp *inTimeStamp,
    UInt32 inBusNumber,
    UInt32 inNumberFrames,
    AudioBufferList *ioData)
{
    coreaudio_microphone_t *microphone = (coreaudio_microphone_t*)inRefCon;
    AudioBufferList bufferList;
    OSStatus status;

    /// Calculate required buffer size
    size_t bufferSize = inNumberFrames * microphone->format.mBytesPerFrame;
    if (bufferSize == 0) {
        RARCH_ERR("[CoreAudio]: Invalid buffer size calculation\n");
        return kAudio_ParamError;
    }

    /// Ensure render buffer is large enough (resize if needed)
    if (microphone->render_buffer_size < bufferSize) {
        if (microphone->render_buffer) {
            free(microphone->render_buffer);
        }
        microphone->render_buffer = calloc(1, bufferSize);
        microphone->render_buffer_size = bufferSize;
        if (!microphone->render_buffer) {
            RARCH_ERR("[CoreAudio]: Failed to allocate render buffer\n");
            return kAudio_MemFullError;
        }
    }

    /// Set up buffer list with reusable buffer
    bufferList.mNumberBuffers = 1;
    bufferList.mBuffers[0].mNumberChannels = 1;
    bufferList.mBuffers[0].mDataByteSize = (UInt32)bufferSize;
    bufferList.mBuffers[0].mData = microphone->render_buffer;

    /// Render audio data
    status = AudioUnitRender(microphone->audio_unit,
                           ioActionFlags,
                           inTimeStamp,
                           inBusNumber,
                           inNumberFrames,
                           &bufferList);

    if (status == noErr) {
        /// Manic QoL: sound that doesn't fit is left out (the game is paused or reads a little slower than it comes).
        /// It was written anyway, over sound that wasn't read yet, with a line in the log for every callback.
        /// All of it is left out, for one gap now and then instead of many small ones, unless it could never fit.
        size_t room = FIFO_WRITE_AVAIL(microphone->sample_buffer);
        size_t bytes_to_write = bufferList.mBuffers[0].mDataByteSize;
        if (bytes_to_write > room) {
            if (bytes_to_write < microphone->sample_buffer->size)
                bytes_to_write = 0;
            else
                bytes_to_write = room - room % microphone->format.mBytesPerFrame;
        }
        if (bytes_to_write > 0)
            fifo_write(microphone->sample_buffer, bufferList.mBuffers[0].mData, bytes_to_write);
        microphone->render_failed = false;
    } else if (!microphone->render_failed) {
        microphone->render_failed = true;
        RARCH_ERR("[CoreAudio]: Failed to render audio: %d\n", status);
    }

    return status;
}

/// Initialize CoreAudio microphone driver
static void *coreaudio_microphone_init(void)
{
    /// For CoreAudio, we don't need a complex driver context
    /// Return a non-NULL placeholder to indicate successful initialization
    return (void*)1; /// Simple placeholder for driver context
}

/// Free CoreAudio microphone driver
static void coreaudio_microphone_free(void *driver_context)
{
    /// This function frees the driver context, not individual microphones
    /// Individual microphones are freed by coreaudio_microphone_close_mic
    (void)driver_context; /// For CoreAudio, we don't need to track driver-specific state
    
    /// Note: The driver context for CoreAudio is just a placeholder
    /// The actual microphone contexts are managed separately
}

/// Read samples from microphone
static int coreaudio_microphone_read(void *driver_context,
                                    void *microphone_context,
                                    void *buf,
                                    size_t size)
{
    coreaudio_microphone_t *microphone = (coreaudio_microphone_t*)microphone_context;
    (void)driver_context; /// Driver context not used
    size_t avail, read_amt;

    if (!microphone || !buf) {
        RARCH_ERR("[CoreAudio]: Invalid parameters in read\n");
        return -1;
    }

    avail = FIFO_READ_AVAIL(microphone->sample_buffer);
    read_amt = MIN(avail, size);

    if (microphone->nonblock && read_amt == 0) {
        return 0; /// Return immediately in non-blocking mode
    }

    if (read_amt > 0) {
        fifo_read(microphone->sample_buffer, buf, read_amt);
    }

    return (int)read_amt;
}

/// Set non-blocking state
static void coreaudio_microphone_set_nonblock_state(void *driver_context, bool state)
{
    /// For CoreAudio, we need to set nonblock for all open microphones
    /// Since we only support one microphone at a time, we don't track a list
    (void)driver_context;
    (void)state;
    
    /// Note: Nonblocking state is now set per-microphone in open_mic
    /// and can be toggled via the microphone context if needed
    RARCH_LOG("[CoreAudio]: Set nonblock state to %s (applies to future microphones)\n", 
             state ? "true" : "false");
}

/// Helper method to set audio format
static void coreaudio_microphone_set_format(coreaudio_microphone_t *microphone, bool use_float)
{
    microphone->use_float = use_float; /// Store the format choice
    microphone->format.mSampleRate = microphone->sample_rate;
    microphone->format.mFormatID = kAudioFormatLinearPCM;
    microphone->format.mFormatFlags = use_float ?
        (kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked) :
        (kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked);
    microphone->format.mFramesPerPacket = 1;
    microphone->format.mChannelsPerFrame = 1;
    microphone->format.mBitsPerChannel = use_float ? 32 : 16;
    microphone->format.mBytesPerFrame = microphone->format.mChannelsPerFrame * microphone->format.mBitsPerChannel / 8;
    microphone->format.mBytesPerPacket = microphone->format.mBytesPerFrame * microphone->format.mFramesPerPacket;

    RARCH_LOG("[CoreAudio] Format setup: sample_rate=%d, bits=%d, bytes_per_frame=%d\n",
              (int)microphone->format.mSampleRate,
              microphone->format.mBitsPerChannel,
              microphone->format.mBytesPerFrame);
}

/// Open microphone device
static void *coreaudio_microphone_open_mic(void *driver_context,
                                         const char *device,
                                         unsigned rate,
                                         unsigned latency,
                                         unsigned *new_rate)
{
    coreaudio_microphone_t *microphone = (coreaudio_microphone_t*)calloc(1, sizeof(*microphone));
    if (!microphone) {
        RARCH_ERR("[CoreAudio]: Failed to allocate microphone context\n");
        return NULL;
    }
    
    (void)driver_context; /// Driver context not used for this implementation

    /// Initialize handle fields
    microphone->sample_rate = rate;
    microphone->use_float = false; /// Default to integer format
    microphone->nonblock = true;   /// Default to non-blocking mode for game usage

    /// Validate requested sample rate
    if (rate != 44100 && rate != 48000) {
        RARCH_WARN("[CoreAudio]: Requested sample rate %u not supported, defaulting to 48000\n", rate);
        rate = 48000;
    }

#if TARGET_OS_IPHONE
    /// Configure audio session
    AVAudioSession *audioSession = [AVAudioSession sharedInstance];
    NSError *error = nil;
    if (!coreaudio_microphone_set_category()) {
        free(microphone);
        return NULL;
    }

    /// Set preferred sample rate
    [audioSession setPreferredSampleRate:rate error:&error];
    if (error) {
        RARCH_ERR("[CoreAudio]: Failed to set preferred sample rate: %s\n", [[error localizedDescription] UTF8String]);
        free(microphone);
        return NULL;
    }

    /// Get actual sample rate
    Float64 actualRate = [audioSession sampleRate];
    if (new_rate) {
        *new_rate = (unsigned)actualRate;
    }
    microphone->sample_rate = (int)actualRate;

    RARCH_LOG("[CoreAudio] Using sample rate: %d Hz\n", microphone->sample_rate);
#else

#endif

    /// Set format using helper method
    coreaudio_microphone_set_format(microphone, false); /// Default to 16-bit integer

    /// Calculate FIFO buffer size
    size_t fifoBufferSize = (latency * microphone->sample_rate * microphone->format.mBytesPerFrame) / 1000;
    if (fifoBufferSize == 0) {
        RARCH_WARN("[CoreAudio]: Calculated FIFO buffer size is 0 for latency: %u, sample_rate: %d, bytes_per_frame: %d\n",
                  latency, microphone->sample_rate, microphone->format.mBytesPerFrame);
        fifoBufferSize = 1024; /// Default to a reasonable buffer size
    }

    RARCH_LOG("[CoreAudio] FIFO buffer size: %zu bytes\n", fifoBufferSize);

    /// Create sample buffer
    microphone->sample_buffer = fifo_new(fifoBufferSize);
    if (!microphone->sample_buffer) {
        RARCH_ERR("[CoreAudio]: Failed to create sample buffer\n");
        free(microphone);
        return NULL;
    }

    /// Initialize audio unit
    AudioComponentDescription desc = {
        .componentType = kAudioUnitType_Output,
#if TARGET_OS_IPHONE
        .componentSubType = kAudioUnitSubType_RemoteIO,
#else
        .componentSubType = kAudioUnitSubType_HALOutput,
#endif
        .componentManufacturer = kAudioUnitManufacturer_Apple,
        .componentFlags = 0,
        .componentFlagsMask = 0
    };

    AudioComponent comp = AudioComponentFindNext(NULL, &desc);
    OSStatus status = AudioComponentInstanceNew(comp, &microphone->audio_unit);
    if (status != noErr) {
        RARCH_ERR("[CoreAudio]: Failed to create audio unit\n");
        goto error;
    }

    /// Enable input
    UInt32 flag = 1;
    status = AudioUnitSetProperty(microphone->audio_unit,
                                 kAudioOutputUnitProperty_EnableIO,
                                 kAudioUnitScope_Input,
                                 1, // Input bus
                                 &flag,
                                 sizeof(flag));
    if (status != noErr) {
        RARCH_ERR("[CoreAudio]: Failed to enable input\n");
        goto error;
    }

    /// Set format using helper method
    coreaudio_microphone_set_format(microphone, false); /// Default to 16-bit integer
    status = AudioUnitSetProperty(microphone->audio_unit,
                                 kAudioUnitProperty_StreamFormat,
                                 kAudioUnitScope_Output,
                                 1, // Input bus
                                 &microphone->format,
                                 sizeof(microphone->format));
    if (status != noErr) {
        RARCH_ERR("[CoreAudio]: Failed to set format: %d\n", status);
        goto error;
    }

    /// Set callback
    AURenderCallbackStruct callback = { coreaudio_input_callback, microphone };
    status = AudioUnitSetProperty(microphone->audio_unit,
                                 kAudioOutputUnitProperty_SetInputCallback,
                                 kAudioUnitScope_Global,
                                 1, // Input bus
                                 &callback,
                                 sizeof(callback));
    if (status != noErr) {
        RARCH_ERR("[CoreAudio]: Failed to set callback\n");
        goto error;
    }

    /// Initialize audio unit
    status = AudioUnitInitialize(microphone->audio_unit);
    if (status != noErr) {
        RARCH_ERR("[CoreAudio]: Failed to initialize audio unit: %d\n", status);
        goto error;
    }

    /// Start audio unit
    status = AudioOutputUnitStart(microphone->audio_unit);
    if (status != noErr) {
        RARCH_ERR("[CoreAudio]: Failed to start audio unit: %d\n", status);
        goto error;
    }
    microphone->is_running = true; /// Manic QoL: so that a core that opens it switched off really has it off

    return microphone;

error:
    if (microphone) {
        if (microphone->audio_unit) {
            AudioComponentInstanceDispose(microphone->audio_unit);
            microphone->audio_unit = nil;
        }
        if (microphone->sample_buffer) {
            fifo_free(microphone->sample_buffer);
            microphone->sample_buffer = NULL;
        }
        free(microphone);
    }
    return NULL;
}

/// Close microphone
static void coreaudio_microphone_close_mic(void *driver_context, void *microphone_context)
{
    coreaudio_microphone_t *microphone = (coreaudio_microphone_t*)microphone_context;
    if (microphone) {
        if (microphone->is_running)
            AudioOutputUnitStop(microphone->audio_unit);
        
        if(microphone->audio_unit) {
            AudioComponentInstanceDispose(microphone->audio_unit);
            microphone->audio_unit = nil;
        }
        if (microphone->sample_buffer)
            fifo_free(microphone->sample_buffer);
        if (microphone->render_buffer)
            free(microphone->render_buffer);
        free(microphone);
    } else {
        RARCH_ERR("[CoreAudio]: Failed to close microphone\n");
    }
    
    AVAudioSessionCategoryOptions options = AVAudioSessionCategoryOptionMixWithOthers |
                                            AVAudioSessionCategoryOptionAllowBluetoothA2DP |
                                            AVAudioSessionCategoryOptionAllowAirPlay;
    settings_t *settings = config_get_ptr();
    if (settings) {
        if (settings->bools.audio_respect_silent_mode) {
            [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryAmbient withOptions:options error:nil];
        } else {
            [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback withOptions:options error:nil];
        }
    } else {
        [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryAmbient withOptions:options error:nil];
    }
}

/// Start microphone
static bool coreaudio_microphone_start_mic(void *driver_context, void *microphone_context)
{
    RARCH_LOG("[CoreAudio]: Starting microphone\n");
    coreaudio_microphone_t *microphone = (coreaudio_microphone_t*)microphone_context;
    if (!microphone) {
        RARCH_ERR("[CoreAudio]: Failed to start microphone\n");
        return false;
    }
    RARCH_LOG("[CoreAudio]: Starting audio unit\n");

#if TARGET_OS_IPHONE
    /// Manic QoL: after the app was in the background the sound session has a category without a microphone
    /// (QoLKeepAlive), so the unit has to be set up again. Without this it stayed silent.
    if (![[AVAudioSession sharedInstance].category isEqualToString:AVAudioSessionCategoryPlayAndRecord]) {
        AudioOutputUnitStop(microphone->audio_unit);
        AudioUnitUninitialize(microphone->audio_unit);
        microphone->is_running = false;
        if (!coreaudio_microphone_set_category())
            return false;
        OSStatus ready = AudioUnitInitialize(microphone->audio_unit);
        if (ready != noErr) {
            RARCH_ERR("[CoreAudio]: Failed to initialize audio unit: %d\n", ready);
            return false;
        }
    }
#endif

    OSStatus status = AudioOutputUnitStart(microphone->audio_unit);
    if (status == noErr) {
        RARCH_LOG("[CoreAudio]: Audio unit started successfully\n");
        microphone->is_running = true;
        return true;
    } else {
        RARCH_ERR("[CoreAudio]: Failed to start microphone: %d\n", status);
    }
    return false;
}

/// Stop microphone
static bool coreaudio_microphone_stop_mic(void *driver_context, void *microphone_context)
{
    coreaudio_microphone_t *microphone = (coreaudio_microphone_t*)microphone_context;
    if (!microphone) {
        RARCH_ERR("[CoreAudio]: Failed to stop microphone\n");
        return false;
    }

    if (microphone->is_running) {
        OSStatus status = AudioOutputUnitStop(microphone->audio_unit);
        if (status == noErr) {
            microphone->is_running = false;
            return true;
        } else {
            RARCH_ERR("[CoreAudio]: Failed to stop microphone: %d\n", status);
        }
    }
    return true; /// Already stopped
}

/// Check if microphone is alive
static bool coreaudio_microphone_mic_alive(const void *driver_context, const void *microphone_context)
{
    coreaudio_microphone_t *microphone = (coreaudio_microphone_t*)microphone_context;
    (void)driver_context;

    return microphone && microphone->is_running;
}

/// Check if microphone uses float samples
static bool coreaudio_microphone_mic_use_float(const void *driver_context, const void *microphone_context)
{
    coreaudio_microphone_t *microphone = (coreaudio_microphone_t*)microphone_context;
    (void)driver_context;

    return microphone && microphone->use_float;
}

/// Get device list (not implemented for CoreAudio)
static struct string_list *coreaudio_microphone_device_list_new(const void *driver_context)
{
    (void)driver_context;
    return NULL;
}

/// Free device list (not implemented for CoreAudio)
static void coreaudio_microphone_device_list_free(const void *driver_context, struct string_list *devices)
{
    (void)driver_context;
    (void)devices;
}


/// CoreAudio microphone driver structure
microphone_driver_t microphone_coreaudio = {
    coreaudio_microphone_init,
    coreaudio_microphone_free,
    coreaudio_microphone_read,
    coreaudio_microphone_set_nonblock_state,
    "coreaudio",
    coreaudio_microphone_device_list_new,
    coreaudio_microphone_device_list_free,
    coreaudio_microphone_open_mic,
    coreaudio_microphone_close_mic,
    coreaudio_microphone_mic_alive,
    coreaudio_microphone_start_mic,
    coreaudio_microphone_stop_mic,
    coreaudio_microphone_mic_use_float
};
