#include "gx.hpp"
#include "__gx.h"

#include "../../gfx/depth_peek.hpp"

#include <dolphin/gx/GXAurora.h>
#include <dolphin/gx/GXCpu2Efb.h>

void GXPeekZ(u16 x, u16 y, u32* z) {
  if (z != nullptr) {
    u32 value = 0;
    if (aurora::gfx::depth_peek::read_latest(x, y, value)) {
      *z = value;
    } else {
      *z = 0;
    }
  }

  GX_WRITE_AURORA(GX_AURORA_REQUEST_DEPTH_SNAPSHOT);
}

u32 GXAuroraColorSnapshot(u32* width, u32* height, u8* out, u32 cap) {
  uint32_t w = 0, h = 0;
  const uint32_t serial = aurora::gfx::depth_peek::copy_latest_color(w, h, out, cap);
  if (width != nullptr) {
    *width = w;
  }
  if (height != nullptr) {
    *height = h;
  }
  return serial;
}

void GXAuroraDepthSnapshotFullSize(bool full) { aurora::gfx::depth_peek::set_full_size(full); }

u32 GXAuroraDepthSnapshot(u32* width, u32* height, u32* out, u32 cap) {
  uint32_t w = 0, h = 0;
  const uint32_t serial = aurora::gfx::depth_peek::copy_latest(w, h, out, cap);
  if (width != nullptr) {
    *width = w;
  }
  if (height != nullptr) {
    *height = h;
  }
  return serial;
}

void GXAuroraDepthSnapshotCrop(u32 x, u32 y, u32 w, u32 h) { aurora::gfx::depth_peek::set_crop(x, y, w, h); }

void GXAuroraDepthSnapshotOrigin(u32* x, u32* y) {
  uint32_t ox = 0, oy = 0;
  aurora::gfx::depth_peek::latest_origin(ox, oy);
  if (x != nullptr) {
    *x = ox;
  }
  if (y != nullptr) {
    *y = oy;
  }
}

void GXAuroraRequestDepthSnapshot(void) { GX_WRITE_AURORA(GX_AURORA_REQUEST_DEPTH_SNAPSHOT); }

void GXAuroraRequestTaggedDepthSnapshot(u32 tag) {
  GX_WRITE_AURORA(GX_AURORA_REQUEST_TAGGED_DEPTH_SNAPSHOT);
  GX_WRITE_U32(tag);
}

u32 GXAuroraLatestDepthSnapshotTag(void) { return aurora::gfx::depth_peek::latest_tag(); }

u32 GXAuroraNextDepthSnapshot(void) { return aurora::gfx::depth_peek::next_snapshot(); }
