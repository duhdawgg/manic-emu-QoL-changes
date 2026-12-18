// Manic QoL build: where a DS frame's time goes, for the game log (a "melonDS DS timing" line
// every 300 frames, about 5 s, from CoreState::Run). Main thread only. Times in nanoseconds.
#pragma once

#include <chrono>

namespace MelonDsDs::ManicTiming {
    using Clock = std::chrono::steady_clock;
    inline long long Since(Clock::time_point start) noexcept {
        return std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now() - start).count();
    }

    struct Window {
        unsigned frames = 0;
        long long runFrame = 0, runFrameMax = 0;     // NDS::RunFrame: emulation (and the 3D renderer's calls)
        long long render = 0, renderMax = 0;         // RenderState::Render: drawing the screens and handing them over
        long long readIssue = 0;                     // own context: the flip blit, glReadPixels and glFlush
        long long readMap = 0, readMapMax = 0;       // own context: mapping last frame's pixels (a wait if not ready)
        long long handOver = 0;                      // own context: video_refresh (the frontend copies the frame)
        long long audio = 0;                         // RenderAudio
        long long frame = 0, frameMax = 0;           // the whole retro_run
    };
    inline Window Current;
}
