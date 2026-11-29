/*
    Copyright 2023 Jesse Talavera-Greenberg

    melonDS DS is free software: you can redistribute it and/or modify it under
    the terms of the GNU General Public License as published by the Free
    Software Foundation, either version 3 of the License, or (at your option)
    any later version.

    melonDS DS is distributed in the hope that it will be useful, but WITHOUT ANY
    WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
    FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

    You should have received a copy of the GNU General Public License along
    with melonDS DS. If not, see http://www.gnu.org/licenses/.
*/

//! The screen layout math in this file is derived from this Geogebra diagram I made: https://www.geogebra.org/m/rc2wpjax

#include "screenlayout.hpp"

#include <array>
#include <climits>
#include <cmath>
#include <cstdint>

#include <GPU3D.h>

#include <glm/gtx/matrix_transform_2d.hpp>
#include <retro_assert.h>

#include "config/config.hpp"
#include "math.hpp"
#include "tracy.hpp"
#include "render/render.hpp"

using std::array;
using std::max;
using glm::inverse;
using glm::ivec2;
using glm::ivec3;
using glm::scale;
using glm::uvec2;
using glm::vec2;
using glm::vec3;
using glm::mat3;

MelonDsDs::ScreenLayoutData::ScreenLayoutData() :
    _dirty(true), // Uninitialized
    orientation(retro::ScreenOrientation::Normal),
    joystickMatrix(1), // Identity matrix
    topScreenMatrix(1),
    bottomScreenMatrix(1),
    bottomScreenMatrixInverse(1),
    hybridScreenMatrix(1),
    pointerMatrix(1),
    hybridRatio(2),
    _numberOfLayouts(1) {
}

MelonDsDs::ScreenLayoutData::~ScreenLayoutData() noexcept {
}

/// For a screen in the top left corner
mat3 NorthwestMatrix(unsigned resolutionScale) noexcept {
    return scale(mat3(1), vec2(resolutionScale));
}

/// For a screen on the bottom that accounts for the screen gap
constexpr mat3 SouthwestMatrix(unsigned resolutionScale, unsigned screenGap) noexcept {
    using namespace MelonDsDs;
    return math::ts<float>(
        vec2(0, resolutionScale * (NDS_SCREEN_HEIGHT + screenGap)),
        vec2(resolutionScale)
    );
}

/// For a screen on the right
constexpr mat3 EastMatrix(unsigned resolutionScale) noexcept {
    using namespace MelonDsDs;
    return math::ts<float>(
        vec2(resolutionScale * NDS_SCREEN_WIDTH, 0),
        vec2(resolutionScale)
    );
}

/// For the west hybrid screen
constexpr mat3 HybridWestMatrix(unsigned resolutionScale, unsigned hybridRatio) noexcept {
    using namespace MelonDsDs;
    return math::ts<float>(
        vec2(0),
        vec2(resolutionScale * hybridRatio)
    );
}

/// For the northeast hybrid screen
constexpr mat3 HybridNortheastMatrix(unsigned resolutionScale, unsigned hybridRatio) noexcept {
    using namespace MelonDsDs;
    return math::ts<float>(
        vec2(resolutionScale * hybridRatio * NDS_SCREEN_WIDTH, 0),
        vec2(resolutionScale)
    );
}

/// For the southeast hybrid screen
constexpr mat3 HybridSoutheastMatrix(unsigned resolutionScale, unsigned hybridRatio) noexcept {
    using namespace MelonDsDs;
    return math::ts<float>(
        vec2(resolutionScale * hybridRatio * NDS_SCREEN_WIDTH, resolutionScale * NDS_SCREEN_HEIGHT * (hybridRatio - 1)),
        vec2(resolutionScale)
    );
}

/// For the east flipped hybrid screen
constexpr mat3 FlippedHybridEastMatrix(unsigned resolutionScale, unsigned hybridRatio) noexcept {
    using namespace MelonDsDs;
    return math::ts<float>(
        vec2(resolutionScale * NDS_SCREEN_WIDTH, 0),
        vec2(resolutionScale * hybridRatio)
    );
}

/// For the northwest flipped hybrid screen
constexpr mat3 FlippedHybridNorthwestMatrix(unsigned resolutionScale, unsigned hybridRatio) noexcept {
    using namespace MelonDsDs;
    return math::ts<float>(
        vec2(0),
        vec2(resolutionScale)
    );
}

/// For the southwest flipped hybrid screen
constexpr mat3 FlippedHybridSouthwestMatrix(unsigned resolutionScale, unsigned hybridRatio) noexcept {
    using namespace MelonDsDs;
    return math::ts<float>(
        vec2(0, resolutionScale * NDS_SCREEN_HEIGHT * (hybridRatio - 1)),
        vec2(resolutionScale)
    );
}

/// For custom layout top screen
mat3 CustomTopScreenMatrix(unsigned resolutionScale, unsigned x, unsigned y, unsigned w, unsigned h) noexcept {
    using namespace MelonDsDs;
    // Use absolute pixel coordinates and dimensions - ignore resolutionScale for custom layouts
    // This ensures the screen renders at exactly the specified pixel size and position
    float scaleX = float(w) / float(NDS_SCREEN_WIDTH);
    float scaleY = float(h) / float(NDS_SCREEN_HEIGHT);
    
    return math::ts<float>(
        vec2(float(x), float(y)),    // Absolute pixel position
        vec2(scaleX, scaleY)         // Absolute scale based on desired pixel size
    );
}

/// For custom layout bottom screen  
mat3 CustomBottomScreenMatrix(unsigned resolutionScale, unsigned x, unsigned y, unsigned w, unsigned h) noexcept {
    using namespace MelonDsDs;
    // Use absolute pixel coordinates and dimensions - ignore resolutionScale for custom layouts
    // This ensures the screen renders at exactly the specified pixel size and position
    float scaleX = float(w) / float(NDS_SCREEN_WIDTH);
    float scaleY = float(h) / float(NDS_SCREEN_HEIGHT);
    
    return math::ts<float>(
        vec2(float(x), float(y)),    // Absolute pixel position
        vec2(scaleX, scaleY)         // Absolute scale based on desired pixel size
    );
}

mat3 MelonDsDs::ScreenLayoutData::GetTopScreenMatrix(unsigned scale) const noexcept {
    ZoneScopedN(TracyFunction);
    switch (Layout()) {
        case ScreenLayout::TopBottom:
        case ScreenLayout::TopOnly:
        case ScreenLayout::LeftRight:
        case ScreenLayout::TurnLeft:
        case ScreenLayout::TurnRight:
        case ScreenLayout::UpsideDown:
            return NorthwestMatrix(scale);
        case ScreenLayout::BottomTop:
            return SouthwestMatrix(scale, screenGap);
        case ScreenLayout::RightLeft:
            return EastMatrix(scale);
        case ScreenLayout::HybridTop:
        case ScreenLayout::HybridBottom:
            return HybridNortheastMatrix(scale, hybridRatio);
        case ScreenLayout::FlippedHybridTop:
        case ScreenLayout::FlippedHybridBottom:
            return FlippedHybridNorthwestMatrix(scale, hybridRatio);
        case ScreenLayout::Custom:
            return CustomTopScreenMatrix(1, customTopX, customTopY, customTopW, customTopH);  // Always use scale=1 for absolute positioning
        default:
            return mat3(1);
    }
}

mat3 MelonDsDs::ScreenLayoutData::GetBottomScreenMatrix(unsigned scale) const noexcept {
    ZoneScopedN(TracyFunction);
    switch (Layout()) {
        case ScreenLayout::TopBottom:
        case ScreenLayout::TurnLeft:
        case ScreenLayout::TurnRight:
        case ScreenLayout::UpsideDown:
            return SouthwestMatrix(scale, screenGap);
        case ScreenLayout::BottomTop:
        case ScreenLayout::BottomOnly:
        case ScreenLayout::RightLeft:
            return NorthwestMatrix(scale);
        case ScreenLayout::LeftRight:
            return EastMatrix(scale);
        case ScreenLayout::HybridTop:
        case ScreenLayout::HybridBottom:
            return HybridSoutheastMatrix(scale, hybridRatio);
        case ScreenLayout::FlippedHybridTop:
        case ScreenLayout::FlippedHybridBottom:
            return FlippedHybridSouthwestMatrix(scale, hybridRatio);
        case ScreenLayout::Custom:
            return CustomBottomScreenMatrix(1, customBottomX, customBottomY, customBottomW, customBottomH);  // Always use scale=1 for absolute positioning
        default:
            return mat3(1);
    }
}

glm::mat3 MelonDsDs::ScreenLayoutData::GetHybridScreenMatrix(unsigned scale) const noexcept {
    ZoneScopedN(TracyFunction);
    switch (Layout()) {
        case ScreenLayout::HybridBottom:
        case ScreenLayout::HybridTop:
            return HybridWestMatrix(scale, hybridRatio);
        case ScreenLayout::FlippedHybridBottom:
        case ScreenLayout::FlippedHybridTop:
            return FlippedHybridEastMatrix(scale, hybridRatio);
        default:
            return mat3(1);
    }
}

void MelonDsDs::ScreenLayoutData::Apply(const CoreConfig& config, const RenderStateWrapper& renderState) noexcept {
#if defined(HAVE_OPENGL) || defined(HAVE_OPENGLES)
    SetScale(renderState.GetRenderMode() == RenderMode::Software ? 1 : config.ScaleFactor());
#else
    SetScale(1);
#endif
    SetLayouts(config.ScreenLayouts());
    HybridSmallScreenLayout(config.SmallScreenLayout());
    ScreenGap(config.ScreenGap());
    HybridRatio(config.HybridRatio());
    
    // Apply custom layout parameters
    SetCustomTop(config.CustomTopX(), config.CustomTopY(), config.CustomTopW(), config.CustomTopH());
    SetCustomBottom(config.CustomBottomX(), config.CustomBottomY(), config.CustomBottomW(), config.CustomBottomH());
    
    // Apply custom buffer size
    customBufferWidth = config.CustomBufferWidth();
    customBufferHeight = config.CustomBufferHeight();

    retro::debug("使用的自定义布局: topX={}, topY={}, topW={}, topH={}, bottomX={}, bottomY={}, bottomW={}, bottomH={}, bufferW={}, bufferH={}",
        config.CustomTopX(), config.CustomTopY(), config.CustomTopW(), config.CustomTopH(),
        config.CustomBottomX(), config.CustomBottomY(), config.CustomBottomW(), config.CustomBottomH(),
        config.CustomBufferWidth(), config.CustomBufferHeight());
    
    Update();
}

void MelonDsDs::ScreenLayoutData::Update() noexcept {
    ZoneScopedN(TracyFunction);

    // These points represent the NDS screen coordinates without transformations
    constexpr array<vec2, 4> baseScreenPoints = {
        vec2(0, 0), // northwest
        vec2(NDS_SCREEN_WIDTH, 0), // northeast
        vec2(NDS_SCREEN_WIDTH, NDS_SCREEN_HEIGHT), // southeast
        vec2(0, NDS_SCREEN_HEIGHT) // southwest
    };

    // Get the matrices we'll be using
    // (except the pointer matrix, we need to compute the buffer size first)
    topScreenMatrix = GetTopScreenMatrix(resolutionScale);
    bottomScreenMatrix = GetBottomScreenMatrix(resolutionScale);
    hybridScreenMatrix = GetHybridScreenMatrix(resolutionScale);
    hybridScreenMatrixInverse = inverse(hybridScreenMatrix);
    bottomScreenMatrixInverse = inverse(bottomScreenMatrix);

    // Transform the base screen points
    if (Layout() == ScreenLayout::Custom) {
        // For custom layout, directly set screen points based on absolute coordinates
        transformedScreenPoints = {
            // Top screen corners
            vec2(customTopX, customTopY),                           // northwest
            vec2(customTopX + customTopW, customTopY),              // northeast
            vec2(customTopX + customTopW, customTopY + customTopH), // southeast
            vec2(customTopX, customTopY + customTopH),              // southwest
            // Bottom screen corners
            vec2(customBottomX, customBottomY),                           // northwest
            vec2(customBottomX + customBottomW, customBottomY),           // northeast
            vec2(customBottomX + customBottomW, customBottomY + customBottomH), // southeast
            vec2(customBottomX, customBottomY + customBottomH),           // southwest
            // Hybrid screen corners (not used for custom layout, but needed for array size)
            vec2(0, 0), vec2(0, 0), vec2(0, 0), vec2(0, 0)
        };
    } else {
        // For standard layouts, use matrix transformations
        transformedScreenPoints = {
            topScreenMatrix * vec3(baseScreenPoints[0], 1),
            topScreenMatrix * vec3(baseScreenPoints[1], 1),
            topScreenMatrix * vec3(baseScreenPoints[2], 1),
            topScreenMatrix * vec3(baseScreenPoints[3], 1),
            bottomScreenMatrix * vec3(baseScreenPoints[0], 1),
            bottomScreenMatrix * vec3(baseScreenPoints[1], 1),
            bottomScreenMatrix * vec3(baseScreenPoints[2], 1),
            bottomScreenMatrix * vec3(baseScreenPoints[3], 1),
            hybridScreenMatrix * vec3(baseScreenPoints[0], 1),
            hybridScreenMatrix * vec3(baseScreenPoints[1], 1),
            hybridScreenMatrix * vec3(baseScreenPoints[2], 1),
            hybridScreenMatrix * vec3(baseScreenPoints[3], 1)
        };
    }

    // We need to compute the buffer size to use it for rendering and the touch screen
    if (Layout() == ScreenLayout::Custom) {
        // User buffer size can be smaller than the union of the two screens after float→int
        // rounding (e.g. topH, bottomY, bottomH each round up). Expand so CopyScaled never OOBs.
        const unsigned userBufferW = customBufferWidth;
        const unsigned userBufferH = customBufferHeight;
        const uint64_t topRight = uint64_t(customTopX) + uint64_t(customTopW);
        const uint64_t topBottom = uint64_t(customTopY) + uint64_t(customTopH);
        const uint64_t botRight = uint64_t(customBottomX) + uint64_t(customBottomW);
        const uint64_t botBottom = uint64_t(customBottomY) + uint64_t(customBottomH);
        const uint64_t requiredW = std::max(topRight, botRight);
        const uint64_t requiredH = std::max(topBottom, botBottom);
        uint64_t bw = std::max<uint64_t>(userBufferW, requiredW);
        uint64_t bh = std::max<uint64_t>(userBufferH, requiredH);
        if (bw > UINT_MAX) {
            retro::warn("Custom layout: required width overflow; clamping to {}", UINT_MAX);
            bw = UINT_MAX;
        }
        if (bh > UINT_MAX) {
            retro::warn("Custom layout: required height overflow; clamping to {}", UINT_MAX);
            bh = UINT_MAX;
        }
        customBufferWidth = static_cast<unsigned>(bw);
        customBufferHeight = static_cast<unsigned>(bh);
        if (customBufferWidth != userBufferW || customBufferHeight != userBufferH) {
            retro::warn(
                "Custom layout: buffer {}x{} is smaller than union of screens (needs at least {}x{}); expanded to {}x{}",
                userBufferW,
                userBufferH,
                static_cast<unsigned>(std::min<uint64_t>(requiredW, UINT_MAX)),
                static_cast<unsigned>(std::min<uint64_t>(requiredH, UINT_MAX)),
                customBufferWidth,
                customBufferHeight
            );
        }
        bufferSize = uvec2(customBufferWidth, customBufferHeight);
    } else {
        // For standard layouts, use the existing logic
        bufferSize = uvec2(0);
        for (const vec2& p : transformedScreenPoints) {
            bufferSize.x = max<unsigned>(bufferSize.x, p.x);
            bufferSize.y = max<unsigned>(bufferSize.y, p.y);
        }
    }

    topScreenTranslation = transformedScreenPoints[0];
    bottomScreenTranslation = transformedScreenPoints[4];
    hybridScreenTranslation = transformedScreenPoints[8];
    pointerMatrix = math::ts<float>(vec2(bufferSize) / 2.0f, vec2(bufferSize) / (2.0f * RETRO_MAX_POINTER_COORDINATE<float>));

    ScreenLayout layout = Layout();
    retro::ScreenOrientation newOrientation = LayoutOrientation(layout);

    if (retro::set_screen_rotation(newOrientation)) {
        // Try to rotate the screen. If that failed...
        pointerMatrix = glm::rotate(pointerMatrix, LayoutAngle(layout));
        orientation = newOrientation;
    } else if (newOrientation != retro::ScreenOrientation::Normal) {
        // A rotation to normal orientation may "fail", even though it's the default.
        // So only log an error if we're trying to rotate to something besides 0 degrees.
        retro::set_error_message("Failed to rotate screen.");
    }

    _dirty = false;
}

retro_game_geometry MelonDsDs::ScreenLayoutData::Geometry(RenderMode renderer) const noexcept {
    retro_game_geometry geometry;
    
    if (Layout() == ScreenLayout::Custom) {
        // For custom layout, use user-configured buffer size to prevent frontend scaling
        // This allows absolute pixel positioning without interference from Libretro's scaling
        unsigned bufferW = customBufferWidth;
        unsigned bufferH = customBufferHeight;
        geometry.base_width = bufferW;
        geometry.base_height = bufferH;
        geometry.max_width = bufferW;
        geometry.max_height = bufferH;
        geometry.aspect_ratio = float(bufferW) / float(bufferH);
    } else {
        // For standard layouts, use the existing logic
        geometry.base_width = BufferWidth();
        geometry.base_height = BufferHeight();
        geometry.max_width = MaxSoftwareRenderedWidth();
        geometry.max_height = MaxSoftwareRenderedHeight();
        geometry.aspect_ratio = BufferAspectRatio();
    }

#if defined(HAVE_OPENGL) || defined(HAVE_OPENGLES)
    if (renderer == RenderMode::OpenGl) {
        if (Layout() == ScreenLayout::Custom) {
            // The OpenGL renderer draws into the frontend's framebuffer, which is created once
            // from these maximums and can't grow later (SET_GEOMETRY ignores them), so they must
            // cover every custom layout the frontend may send while the game runs: Manic sends
            // device pixels and swaps width and height when the device rotates. RetroArch makes
            // the framebuffer a square, rounded up to a power of two, so the usual worst case
            // (2868 px, the tallest iPhone screen; 3840 px for 4K AirPlay) needs 4096 anyway.
            // The upscaling factor doesn't matter here: custom rects are in output pixels.
            // (The generic maximum below, 8198 px, would become a 16384x16384 framebuffer:
            // about 1 GB, which a phone can't allocate.)
            const unsigned maxSize = std::max({MAX_CUSTOM_OPENGL_BUFFER_SIZE, customBufferWidth, customBufferHeight});
            geometry.max_width = maxSize;
            geometry.max_height = maxSize;
        } else {
            geometry.max_width = MaxOpenGlRenderedWidth();
            geometry.max_height = MaxOpenGlRenderedHeight();
        }
    }
#endif
    static_assert(MaxSoftwareRenderedWidth() > 0);
    static_assert(MaxSoftwareRenderedHeight() > 0);
    retro_assert(geometry.base_width > 0);
    retro_assert(geometry.base_height > 0);
    retro_assert(geometry.max_height >= geometry.base_height);
    retro_assert(geometry.max_width >= geometry.base_width);
    retro_assert(std::isfinite(geometry.aspect_ratio));

    return geometry;
}
