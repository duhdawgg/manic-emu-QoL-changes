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

#include "buffer.hpp"
#include "screenlayout.hpp"
#include "tracy.hpp"
#include <algorithm>

#include <cstring>

using glm::uvec2;

MelonDsDs::PixelBuffer::PixelBuffer(unsigned width, unsigned height) noexcept :
    PixelBuffer(uvec2(width, height)) {
}

MelonDsDs::PixelBuffer::PixelBuffer(uvec2 size) noexcept :
    size(size),
    stride(size.x * sizeof(uint32_t)),
    buffer(size.x * size.y, 0) {
}

void MelonDsDs::PixelBuffer::SetSize(uvec2 newSize) noexcept {
    ZoneScopedN(TracyFunction);
    if (newSize == size)
        return;

    size = newSize;
    stride = size.x * sizeof(uint32_t);
    buffer.resize(size.x * size.y);
}

void MelonDsDs::PixelBuffer::Clear() noexcept {
    memset(buffer.data(), 0, buffer.size() * sizeof(buffer[0]));
}

void MelonDsDs::PixelBuffer::CopyDirect(const uint32_t* source, uvec2 destination) noexcept {
    ZoneScopedN(TracyFunction);
    memcpy(&this->operator[](destination), source, NDS_SCREEN_AREA<size_t> * PIXEL_SIZE);
}

void MelonDsDs::PixelBuffer::CopyRows(const uint32_t* source, uvec2 destination, uvec2 destinationSize) noexcept {
    ZoneScopedN(TracyFunction);
    for (unsigned y = 0; y < destinationSize.y; y++) {
        // For each row of the rendered screen...
        memcpy(
            &this->operator[](uvec2(destination.x, destination.y + y)),
            source + (y * destinationSize.x),
            destinationSize.x * PIXEL_SIZE
        );
    }
}

void MelonDsDs::PixelBuffer::CopyScaled(const uint32_t* source, uvec2 sourceSize, uvec2 destination, uvec2 destinationSize) noexcept {
    ZoneScopedN(TracyFunction);
    if (destinationSize.x == 0 || destinationSize.y == 0)
        return;
    if (destination.x >= size.x || destination.y >= size.y)
        return; // entirely outside the framebuffer

    // Nearest-neighbor scaling; destination pixels outside the framebuffer are skipped.
    // This runs every frame at device resolution (Manic's custom layout), so instead of a
    // division per pixel, each output column's source column is looked up in a table built
    // once per call, and an output row that shows the same source row as the one above it
    // (most of them when scaling up) is copied whole. Same pixel mapping as before:
    // source = destination * sourceSize / destinationSize, clamped to the source.
    const unsigned width = std::min(destinationSize.x, size.x - destination.x);
    const unsigned height = std::min(destinationSize.y, size.y - destination.y);

    scaleColumns.resize(width);
    for (unsigned destX = 0; destX < width; destX++) {
        scaleColumns[destX] = std::min((destX * sourceSize.x) / destinationSize.x, sourceSize.x - 1);
    }

    const uint32_t* previousRow = nullptr;
    unsigned previousSrcY = 0;
    for (unsigned destY = 0; destY < height; destY++) {
        const unsigned srcY = std::min((destY * sourceSize.y) / destinationSize.y, sourceSize.y - 1);
        uint32_t* row = buffer.data() + size_t(destination.y + destY) * size.x + destination.x;

        if (previousRow && srcY == previousSrcY) {
            memcpy(row, previousRow, width * sizeof(uint32_t));
        }
        else {
            const uint32_t* sourceRow = source + size_t(srcY) * sourceSize.x;
            const unsigned* columns = scaleColumns.data();
            for (unsigned destX = 0; destX < width; destX++) {
                row[destX] = sourceRow[columns[destX]];
            }
        }

        previousRow = row;
        previousSrcY = srcY;
    }
}
