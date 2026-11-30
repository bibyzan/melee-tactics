#pragma once

#include "types.hpp"

#include <vector>

namespace aurora::gfx::depth_peek {

void initialize();
void shutdown();

void request_snapshot() noexcept;
bool read_latest(uint16_t x, uint16_t y, uint32_t& z) noexcept;
/* The whole latest snapshot (24-bit GX depth per pixel, row by row) into out,
 * up to cap values. Returns its serial, 0 before the first. */
/* Snapshots at the render target's own resolution (for whole-frame readers)
 * rather than the logical framebuffer GXPeekZ addresses. */
void set_full_size(bool full) noexcept;
/* In full-size mode, snapshot only this box of the frame (w == 0: all of it);
 * latest_origin is where the latest snapshot's box starts. */
void set_crop(uint32_t x, uint32_t y, uint32_t w, uint32_t h) noexcept;
void latest_origin(uint32_t& x, uint32_t& y) noexcept;
/* A tag the next snapshots carry, so a reader can tell its own from older
 * ones still in flight; latest_tag is the latest snapshot's. */
void set_request_tag(uint32_t tag) noexcept;
uint32_t latest_tag() noexcept;
/* In full-size mode: makes the oldest snapshot not yet taken the latest (so
 * copy_latest and copy_latest_color read it) and returns its tag; 0 when
 * none is waiting. */
uint32_t next_snapshot() noexcept;
uint32_t copy_latest(uint32_t& width, uint32_t& height, uint32_t* out, size_t cap) noexcept;
/* The latest full-size snapshot's colour as RGBA8 (the render target's own
 * size, row by row) into out, up to cap bytes. Returns the serial it shares
 * with its depth, 0 when there is none. */
uint32_t copy_latest_color(uint32_t& width, uint32_t& height, uint8_t* out, size_t cap) noexcept;

void encode_frame_snapshot(const wgpu::CommandEncoder& cmd, const wgpu::TextureView& depthView,
                           const wgpu::Texture& colorTexture, wgpu::Extent3D sourceSize,
                           uint32_t msaaSamples) noexcept;
void after_submit() noexcept;

namespace testing {
void reset() noexcept;
bool snapshot_requested() noexcept;
void set_latest(uint32_t width, uint32_t height, const std::vector<uint32_t>& data);
} // namespace testing

} // namespace aurora::gfx::depth_peek
