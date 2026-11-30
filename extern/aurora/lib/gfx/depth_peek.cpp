#include "depth_peek.hpp"

#include "../dolphin/vi/vi_internal.hpp"
#include "../gx/gx.hpp"
#include "../gfx/render_worker.hpp"
#include "../webgpu/gpu.hpp"
#include "../webgpu/gpu_prof.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <array>
#include <chrono>
#include <mutex>
#include <string>

#include <magic_enum.hpp>
#include <tracy/Tracy.hpp>

namespace aurora::gfx::depth_peek {
namespace {
Module Log("aurora::gfx::depth_peek");

using webgpu::g_device;
using webgpu::g_instance;
using webgpu::g_queue;

using Clock = std::chrono::steady_clock;

constexpr size_t SlotCount = 8; // whole-frame readers (the move-icon bake) keep several in flight
constexpr uint32_t WorkgroupSizeX = 8;
constexpr uint32_t WorkgroupSizeY = 8;
constexpr uint32_t DepthPeekSnapshotHz = 30;
constexpr auto SnapshotInterval = std::chrono::nanoseconds{1'000'000'000 / DepthPeekSnapshotHz};

struct Params {
  uint32_t dstWidth = 0;
  uint32_t dstHeight = 0;
  uint32_t srcWidth = 0;
  uint32_t srcHeight = 0;
  float offsetX = 0.f;
  float offsetY = 0.f;
  float scaleX = 1.f;
  float scaleY = 1.f;
};
static_assert(sizeof(Params) == 32);

struct LatestSnapshot {
  uint32_t width = 0;
  uint32_t height = 0;
  std::vector<uint32_t> data;
  uint32_t originX = 0; ///< where a cropped snapshot's box starts in the frame
  uint32_t originY = 0;
  uint32_t tag = 0;     ///< the tag of the request it answered
};

enum class SlotState : uint8_t {
  Available,
  CopySubmitted,
  MapPending,
};

struct Slot {
  wgpu::Buffer storageBuffer;
  wgpu::Buffer readbackBuffer;
  wgpu::Buffer paramsBuffer;
  uint32_t width = 0;
  uint32_t height = 0;
  uint64_t byteSize = 0;
  SlotState state = SlotState::Available;
  /* The frame's colour too, in full-size snapshots (whole-frame readers). */
  wgpu::Buffer colorBuffer;
  uint32_t colorWidth = 0;
  uint32_t colorHeight = 0;
  uint32_t colorRowBytes = 0;
  wgpu::TextureFormat colorFormat = wgpu::TextureFormat::Undefined;
  bool withColor = false;
  int pendingMaps = 0;
  bool depthMapped = false;
  bool colorMapped = false;
  uint32_t originX = 0;
  uint32_t originY = 0;
  uint32_t tag = 0;
};

struct PendingMap {
  size_t slotIdx = 0;
  wgpu::Buffer readbackBuffer;
  uint64_t byteSize = 0;
  bool color = false;
};

bool g_enabled = false;
std::array<Slot, SlotCount> g_slots;
size_t g_nextSlot = 0;
wgpu::BindGroupLayout g_bindGroupLayout;
wgpu::ComputePipeline g_pipeline;
bool g_snapshotRequested = false;
Clock::time_point g_nextSnapshotTime;
LatestSnapshot g_latest;
/* The latest full-size snapshot's colour, RGBA8, row by row. */
struct LatestColor {
  uint32_t width = 0;
  uint32_t height = 0;
  std::vector<uint8_t> rgba;
} g_latestColor;
/* Counts finished snapshots, so a reader can wait for one taken after it
 * changed the scene. */
uint32_t g_serial = 0;
/* Snapshots at the render target's own size instead of the logical one. */
bool g_fullSize = false;
bool g_warnedFormat = false;
/* Set by a whole-frame reader with its request; the snapshot carries it. */
uint32_t g_requestTag = 0;
/* In full-size mode, only this box of the frame (w == 0: all of it). */
struct {
  uint32_t x = 0, y = 0, w = 0, h = 0;
} g_crop;
/* Full-size snapshots not yet taken by next_snapshot, oldest first: several
 * can finish between two reads, and each answers its own request. */
struct Published {
  LatestSnapshot depth;
  LatestColor color;
};
std::vector<Published> g_backlog;
constexpr size_t BacklogCap = 16;
std::mutex g_mutex;

constexpr std::string_view ShaderPreamble = R"(
struct Params {
    dstSize: vec2u,
    srcSize: vec2u,
    offset: vec2f,
    scale: vec2f,
};

@group(0) @binding(1) var<storage, read_write> out_z: array<u32>;
@group(0) @binding(2) var<uniform> params: Params;
)"sv;

constexpr std::string_view ReversedZBody = R"(
fn gx_z24(depth: f32) -> u32 {
    return min(u32(clamp(1.0 - depth, 0.0, 1.0) * 16777215.0 + 0.5), 0x00ffffffu);
}
)"sv;

constexpr std::string_view ForwardZBody = R"(
fn gx_z24(depth: f32) -> u32 {
    return min(u32(clamp(depth, 0.0, 1.0) * 16777215.0 + 0.5), 0x00ffffffu);
}
)"sv;

constexpr std::string_view ShaderMain = R"(
@group(0) @binding(0) var src: texture_depth_2d;

fn load_depth(coord: vec2i) -> f32 {
    return textureLoad(src, coord, 0);
}

@compute @workgroup_size(8, 8, 1)
fn cs_main(@builtin(global_invocation_id) id: vec3u) {
    if (id.x >= params.dstSize.x || id.y >= params.dstSize.y) {
        return;
    }

    let dstCenter = vec2f(vec2u(id.xy)) + vec2f(0.5, 0.5);
    let srcPixel = clamp(vec2i(floor(params.offset + dstCenter * params.scale)), vec2i(0, 0),
                         vec2i(params.srcSize) - vec2i(1, 1));
    let depth = load_depth(srcPixel);
    out_z[id.y * params.dstSize.x + id.x] = gx_z24(depth);
}
)"sv;

std::string build_shader_source() {
  std::string source;
  source.reserve(ShaderPreamble.size() + ReversedZBody.size() + ShaderMain.size());
  source += ShaderPreamble;
  source += gx::UseReversedZ ? ReversedZBody : ForwardZBody;
  source += ShaderMain;
  return source;
}

wgpu::ComputePipeline create_pipeline(const wgpu::BindGroupLayout& bindGroupLayout, const char* label) {
  const auto shaderSource = build_shader_source();
  const wgpu::ShaderSourceWGSL wgslSource{wgpu::ShaderSourceWGSL::Init{
      .code = shaderSource.c_str(),
  }};
  const wgpu::ShaderModuleDescriptor moduleDescriptor{
      .nextInChain = &wgslSource,
      .label = label,
  };
  const auto module = g_device.CreateShaderModule(&moduleDescriptor);

  const wgpu::PipelineLayoutDescriptor layoutDescriptor{
      .bindGroupLayoutCount = 1,
      .bindGroupLayouts = &bindGroupLayout,
  };
  const auto pipelineLayout = g_device.CreatePipelineLayout(&layoutDescriptor);
  const wgpu::ComputePipelineDescriptor pipelineDescriptor{
      .label = label,
      .layout = pipelineLayout,
      .compute =
          wgpu::ComputeState{
              .module = module,
              .entryPoint = "cs_main",
          },
  };
  return g_device.CreateComputePipeline(&pipelineDescriptor);
}

wgpu::BindGroupLayout create_bind_group_layout(const char* label) {
  constexpr std::array entries{
      wgpu::BindGroupLayoutEntry{
          .binding = 0,
          .visibility = wgpu::ShaderStage::Compute,
          .texture =
              wgpu::TextureBindingLayout{
                  .sampleType = wgpu::TextureSampleType::Depth,
                  .viewDimension = wgpu::TextureViewDimension::e2D,
              },
      },
      wgpu::BindGroupLayoutEntry{
          .binding = 1,
          .visibility = wgpu::ShaderStage::Compute,
          .buffer =
              wgpu::BufferBindingLayout{
                  .type = wgpu::BufferBindingType::Storage,
              },
      },
      wgpu::BindGroupLayoutEntry{
          .binding = 2,
          .visibility = wgpu::ShaderStage::Compute,
          .buffer =
              wgpu::BufferBindingLayout{
                  .type = wgpu::BufferBindingType::Uniform,
              },
      },
  };
  const wgpu::BindGroupLayoutDescriptor descriptor{
      .label = label,
      .entryCount = entries.size(),
      .entries = entries.data(),
  };
  return g_device.CreateBindGroupLayout(&descriptor);
}

Params make_params(wgpu::Extent3D sourceSize, Vec2<uint32_t> dstSize) noexcept {
  Params params{
      .dstWidth = dstSize.x,
      .dstHeight = dstSize.y,
      .srcWidth = sourceSize.width,
      .srcHeight = sourceSize.height,
  };

  if (gx::g_gxState.viewportPolicy == AURORA_VIEWPORT_NATIVE) {
    return params;
  }

  const auto logicalSize = vi::configured_fb_size();
  if (logicalSize.x == 0 || logicalSize.y == 0 || sourceSize.width == 0 || sourceSize.height == 0) {
    return params;
  }

  const bool stretch = gx::g_gxState.viewportPolicy == AURORA_VIEWPORT_STRETCH;
  const float scaleX = static_cast<float>(sourceSize.width) / static_cast<float>(logicalSize.x);
  const float scaleY = static_cast<float>(sourceSize.height) / static_cast<float>(logicalSize.y);
  const float scale = std::min(scaleX, scaleY);
  params.scaleX = stretch ? scaleX : scale;
  params.scaleY = stretch ? scaleY : scale;
  params.offsetX =
      stretch ? 0.f : (static_cast<float>(sourceSize.width) - static_cast<float>(logicalSize.x) * scale) * 0.5f;
  params.offsetY =
      stretch ? 0.f : (static_cast<float>(sourceSize.height) - static_cast<float>(logicalSize.y) * scale) * 0.5f;
  return params;
}

bool ensure_slot(Slot& slot, uint32_t width, uint32_t height) {
  const uint64_t byteSize = static_cast<uint64_t>(width) * static_cast<uint64_t>(height) * sizeof(uint32_t);
  if (slot.storageBuffer && slot.width == width && slot.height == height && slot.byteSize == byteSize) {
    return true;
  }

  slot.storageBuffer = {};
  slot.readbackBuffer = {};
  slot.paramsBuffer = {};
  slot.width = width;
  slot.height = height;
  slot.byteSize = byteSize;

  if (byteSize == 0 || byteSize > UINT32_MAX) {
    return false;
  }

  const wgpu::BufferDescriptor storageDescriptor{
      .label = "Depth Peek Storage Buffer",
      .usage = wgpu::BufferUsage::Storage | wgpu::BufferUsage::CopySrc,
      .size = byteSize,
  };
  slot.storageBuffer = g_device.CreateBuffer(&storageDescriptor);

  const wgpu::BufferDescriptor readbackDescriptor{
      .label = "Depth Peek Readback Buffer",
      .usage = wgpu::BufferUsage::MapRead | wgpu::BufferUsage::CopyDst,
      .size = byteSize,
  };
  slot.readbackBuffer = g_device.CreateBuffer(&readbackDescriptor);

  const wgpu::BufferDescriptor paramsDescriptor{
      .label = "Depth Peek Params Buffer",
      .usage = wgpu::BufferUsage::Uniform | wgpu::BufferUsage::CopyDst,
      .size = sizeof(Params),
  };
  slot.paramsBuffer = g_device.CreateBuffer(&paramsDescriptor);
  return slot.storageBuffer && slot.readbackBuffer && slot.paramsBuffer;
}

Slot* find_available_slot(uint32_t width, uint32_t height) {
  for (size_t i = 0; i < g_slots.size(); ++i) {
    const size_t idx = (g_nextSlot + i) % g_slots.size();
    auto& slot = g_slots[idx];
    if (slot.state != SlotState::Available) {
      continue;
    }
    if (!ensure_slot(slot, width, height)) {
      continue;
    }
    g_nextSlot = (idx + 1) % g_slots.size();
    return &slot;
  }
  return nullptr;
}

float half_to_float(uint16_t h) {
  const uint32_t sign = (h >> 15) & 1, exp = (h >> 10) & 0x1f, mant = h & 0x3ff;
  float v;
  if (exp == 0) {
    v = std::ldexp(static_cast<float>(mant), -24);
  } else if (exp == 31) {
    v = mant ? 0.f : 65504.f;
  } else {
    v = std::ldexp(static_cast<float>(mant | 0x400), static_cast<int>(exp) - 25);
  }
  return sign ? -v : v;
}

/* Both maps of a slot (depth, and colour when it has one) are in: publish
 * them together under one serial, so a reader gets one frame's pair. */
void publish_slot(Slot& slot) {
  bool published = false;
  /* Full-size snapshots only join the backlog: the reader takes them in turn
   * (next_snapshot), and the one it is reading stays put meanwhile, even as
   * readbacks finish on other threads. */
  LatestSnapshot depth;
  LatestColor color;
  auto& g_latest = g_fullSize ? depth : ::aurora::gfx::depth_peek::g_latest;
  auto& g_latestColor = g_fullSize ? color : ::aurora::gfx::depth_peek::g_latestColor;
  if (slot.depthMapped) {
    const auto valueCount = static_cast<size_t>(slot.width) * static_cast<size_t>(slot.height);
    const auto* mapped =
        static_cast<const uint32_t*>(slot.readbackBuffer.GetConstMappedRange(0, valueCount * sizeof(uint32_t)));
    if (mapped != nullptr) {
      g_latest.width = slot.width;
      g_latest.height = slot.height;
      g_latest.originX = slot.originX;
      g_latest.originY = slot.originY;
      g_latest.tag = slot.tag;
      g_latest.data.assign(mapped, mapped + valueCount);
      published = true;
    }
    slot.readbackBuffer.Unmap();
  }
  if (slot.colorMapped) {
    const auto* mapped = static_cast<const uint8_t*>(
        slot.colorBuffer.GetConstMappedRange(0, static_cast<size_t>(slot.colorRowBytes) * slot.colorHeight));
    if (mapped != nullptr) {
      g_latestColor.width = slot.colorWidth;
      g_latestColor.height = slot.colorHeight;
      g_latestColor.rgba.resize(static_cast<size_t>(slot.colorWidth) * slot.colorHeight * 4);
      const auto f = slot.colorFormat;
      const bool bgra = f == wgpu::TextureFormat::BGRA8Unorm || f == wgpu::TextureFormat::BGRA8UnormSrgb;
      for (uint32_t y = 0; y < slot.colorHeight; ++y) {
        const uint8_t* src = mapped + static_cast<size_t>(y) * slot.colorRowBytes;
        uint8_t* dst = g_latestColor.rgba.data() + static_cast<size_t>(y) * slot.colorWidth * 4;
        for (uint32_t x = 0; x < slot.colorWidth; ++x) {
          if (f == wgpu::TextureFormat::RGB10A2Unorm) {
            uint32_t v;
            std::memcpy(&v, src + x * 4, 4);
            dst[x * 4 + 0] = static_cast<uint8_t>((v & 0x3ff) >> 2);
            dst[x * 4 + 1] = static_cast<uint8_t>(((v >> 10) & 0x3ff) >> 2);
            dst[x * 4 + 2] = static_cast<uint8_t>(((v >> 20) & 0x3ff) >> 2);
            dst[x * 4 + 3] = static_cast<uint8_t>(((v >> 30) & 3) * 85);
          } else if (f == wgpu::TextureFormat::RGBA16Float) {
            for (int c = 0; c < 4; ++c) {
              uint16_t h;
              std::memcpy(&h, src + x * 8 + c * 2, 2);
              const float v = half_to_float(h);
              dst[x * 4 + c] = static_cast<uint8_t>(std::clamp(v, 0.f, 1.f) * 255.f + 0.5f);
            }
          } else {
            dst[x * 4 + 0] = src[x * 4 + (bgra ? 2 : 0)];
            dst[x * 4 + 1] = src[x * 4 + 1];
            dst[x * 4 + 2] = src[x * 4 + (bgra ? 0 : 2)];
            dst[x * 4 + 3] = src[x * 4 + 3];
          }
        }
      }
    }
    slot.colorBuffer.Unmap();
  } else if (published && slot.withColor) {
    /* A colour map that failed: no stale colour beside this depth. */
    g_latestColor = {};
  }
  if (published) {
    g_serial++;
    if (g_fullSize) {
      if (g_backlog.size() >= BacklogCap) {
        g_backlog.erase(g_backlog.begin());
      }
      g_backlog.push_back({std::move(depth), slot.withColor ? std::move(color) : LatestColor{}});
    }
  }
  slot.depthMapped = slot.colorMapped = false;
  slot.state = SlotState::Available;
}

void complete_slot(size_t slotIdx, bool color, wgpu::MapAsyncStatus status, wgpu::StringView message) {
  std::lock_guard lock{g_mutex};
  auto& slot = g_slots[slotIdx];
  if (status == wgpu::MapAsyncStatus::Success) {
    (color ? slot.colorMapped : slot.depthMapped) = true;
  } else if (status != wgpu::MapAsyncStatus::CallbackCancelled && status != wgpu::MapAsyncStatus::Aborted) {
    Log.warn("Depth Peek readback mapping failed {}: {}", magic_enum::enum_name(status), message);
  }
  if (--slot.pendingMaps <= 0) {
    publish_slot(slot);
  }
}
} // namespace

void initialize() {
  if (!webgpu::g_hasCoreFeatures) {
    return;
  }
  g_bindGroupLayout = create_bind_group_layout("Depth Peek Bind Group Layout");
  g_pipeline = create_pipeline(g_bindGroupLayout, "Depth Peek Pipeline");
  g_enabled = true;
}

void shutdown() {
  testing::reset();
  g_pipeline = {};
  g_bindGroupLayout = {};
  for (auto& slot : g_slots) {
    slot = {};
  }
}

void request_snapshot() noexcept {
  if (!g_enabled) {
    return;
  }
  std::lock_guard lock{g_mutex};
  g_snapshotRequested = true;
}

bool read_latest(uint16_t x, uint16_t y, uint32_t& z) noexcept {
  std::lock_guard lock{g_mutex};
  if (x >= g_latest.width || y >= g_latest.height || g_latest.data.empty()) {
    return false;
  }
  z = g_latest.data[static_cast<size_t>(y) * g_latest.width + x] & 0x00ffffffu;
  return true;
}

uint32_t copy_latest_color(uint32_t& width, uint32_t& height, uint8_t* out, size_t cap) noexcept {
  std::lock_guard lock{g_mutex};
  if (g_latestColor.rgba.empty()) {
    return 0;
  }
  width = g_latestColor.width;
  height = g_latestColor.height;
  if (out != nullptr) {
    std::copy_n(g_latestColor.rgba.data(), std::min(cap, g_latestColor.rgba.size()), out);
  }
  return g_serial;
}

void set_crop(uint32_t x, uint32_t y, uint32_t w, uint32_t h) noexcept {
  std::lock_guard lock{g_mutex};
  g_crop = {x, y, w, h};
}

void latest_origin(uint32_t& x, uint32_t& y) noexcept {
  std::lock_guard lock{g_mutex};
  x = g_latest.originX;
  y = g_latest.originY;
}

void set_request_tag(uint32_t tag) noexcept {
  std::lock_guard lock{g_mutex};
  g_requestTag = tag;
}

uint32_t next_snapshot() noexcept {
  std::lock_guard lock{g_mutex};
  if (g_backlog.empty()) {
    return 0;
  }
  g_latest = std::move(g_backlog.front().depth);
  g_latestColor = std::move(g_backlog.front().color);
  g_backlog.erase(g_backlog.begin());
  g_serial++;
  return g_latest.tag;
}

uint32_t latest_tag() noexcept {
  std::lock_guard lock{g_mutex};
  return g_latest.tag;
}

void set_full_size(bool full) noexcept {
  std::lock_guard lock{g_mutex};
  g_fullSize = full;
  g_backlog.clear();
}

uint32_t copy_latest(uint32_t& width, uint32_t& height, uint32_t* out, size_t cap) noexcept {
  std::lock_guard lock{g_mutex};
  if (g_latest.data.empty()) {
    return 0;
  }
  width = g_latest.width;
  height = g_latest.height;
  if (out != nullptr) {
    const size_t n = std::min(cap, g_latest.data.size());
    for (size_t i = 0; i < n; i++) {
      out[i] = g_latest.data[i] & 0x00ffffffu;
    }
  }
  return g_serial;
}

void encode_frame_snapshot(const wgpu::CommandEncoder& cmd, const wgpu::TextureView& depthView,
                           const wgpu::Texture& colorTexture, wgpu::Extent3D sourceSize,
                           uint32_t msaaSamples) noexcept {
  if (!g_enabled) {
    return;
  }

  ZoneScoped;
  const auto now = Clock::now();
  {
    std::lock_guard lock{g_mutex};
    if (!g_snapshotRequested || (now < g_nextSnapshotTime && !g_fullSize)) {
      return;
    }
    g_snapshotRequested = false;
    g_nextSnapshotTime = now + SnapshotInterval;
  }

  bool fullSize;
  uint32_t cropX = 0, cropY = 0, cropW = sourceSize.width, cropH = sourceSize.height;
  {
    std::lock_guard lock{g_mutex};
    fullSize = g_fullSize;
    if (fullSize && g_crop.w > 0 && g_crop.h > 0 && g_crop.x < sourceSize.width && g_crop.y < sourceSize.height) {
      cropX = g_crop.x;
      cropY = g_crop.y;
      cropW = std::min(g_crop.w, sourceSize.width - cropX);
      cropH = std::min(g_crop.h, sourceSize.height - cropY);
    }
  }
  const auto dstSize = fullSize ? Vec2<uint32_t>{cropW, cropH} : vi::configured_fb_size();
  if (!depthView || dstSize.x == 0 || dstSize.y == 0 || sourceSize.width == 0 || sourceSize.height == 0) {
    return;
  }
  if (msaaSamples > 1) {
    Log.fatal("Depth Peek from multisampled EFB targets is not supported");
  }

  const Params params = fullSize ? Params{.dstWidth = dstSize.x,
                                          .dstHeight = dstSize.y,
                                          .srcWidth = sourceSize.width,
                                          .srcHeight = sourceSize.height,
                                          .offsetX = static_cast<float>(cropX),
                                          .offsetY = static_cast<float>(cropY)}
                                 : make_params(sourceSize, dstSize);
  wgpu::Buffer storageBuffer;
  wgpu::Buffer readbackBuffer;
  wgpu::Buffer paramsBuffer;
  wgpu::Buffer colorBuffer;
  uint64_t byteSize = 0;
  uint32_t colorWidth = 0, colorHeight = 0, colorRowBytes = 0;
  {
    std::lock_guard lock{g_mutex};
    auto* slot = find_available_slot(dstSize.x, dstSize.y);
    if (slot == nullptr) {
      return;
    }
    slot->state = SlotState::CopySubmitted;
    slot->tag = g_requestTag;
    slot->originX = fullSize ? cropX : 0;
    slot->originY = fullSize ? cropY : 0;
    storageBuffer = slot->storageBuffer;
    readbackBuffer = slot->readbackBuffer;
    paramsBuffer = slot->paramsBuffer;
    byteSize = slot->byteSize;
    slot->withColor = false;
    const auto format = colorTexture ? colorTexture.GetFormat() : wgpu::TextureFormat::Undefined;
    uint32_t pixelBytes = 0;
    switch (format) {
    case wgpu::TextureFormat::BGRA8Unorm:
    case wgpu::TextureFormat::BGRA8UnormSrgb:
    case wgpu::TextureFormat::RGBA8Unorm:
    case wgpu::TextureFormat::RGBA8UnormSrgb:
    case wgpu::TextureFormat::RGB10A2Unorm:
      pixelBytes = 4;
      break;
    case wgpu::TextureFormat::RGBA16Float:
      pixelBytes = 8;
      break;
    default:
      break;
    }
    if (fullSize && colorTexture && pixelBytes == 0 && !g_warnedFormat) {
      g_warnedFormat = true;
      Log.warn("Depth Peek: no colour readback from format {}", magic_enum::enum_name(format));
    }
    if (fullSize && pixelBytes != 0 && colorTexture.GetSampleCount() == 1 && cropX < colorTexture.GetWidth() &&
        cropY < colorTexture.GetHeight()) {
      colorWidth = std::min(cropW, colorTexture.GetWidth() - cropX);
      colorHeight = std::min(cropH, colorTexture.GetHeight() - cropY);
      colorRowBytes = (colorWidth * pixelBytes + 255) & ~255u;
      const uint64_t colorBytes = static_cast<uint64_t>(colorRowBytes) * colorHeight;
      if (!slot->colorBuffer || slot->colorBuffer.GetSize() != colorBytes) {
        const wgpu::BufferDescriptor colorDescriptor{
            .label = "Depth Peek Color Readback Buffer",
            .usage = wgpu::BufferUsage::MapRead | wgpu::BufferUsage::CopyDst,
            .size = colorBytes,
        };
        slot->colorBuffer = g_device.CreateBuffer(&colorDescriptor);
      }
      slot->colorWidth = colorWidth;
      slot->colorHeight = colorHeight;
      slot->colorRowBytes = colorRowBytes;
      slot->colorFormat = format;
      slot->withColor = slot->colorBuffer != nullptr;
      colorBuffer = slot->withColor ? slot->colorBuffer : wgpu::Buffer{};
    }
  }

  AURORA_ASSERT(render_worker::is_worker_thread(), "Depth peek queue write must run on the render worker");
  g_queue.WriteBuffer(paramsBuffer, 0, &params, sizeof(params));

  const std::array bindGroupEntries{
      wgpu::BindGroupEntry{
          .binding = 0,
          .textureView = depthView,
      },
      wgpu::BindGroupEntry{
          .binding = 1,
          .buffer = storageBuffer,
          .size = byteSize,
      },
      wgpu::BindGroupEntry{
          .binding = 2,
          .buffer = paramsBuffer,
          .size = sizeof(Params),
      },
  };
  const wgpu::BindGroupDescriptor bindGroupDescriptor{
      .label = "Depth Peek Bind Group",
      .layout = g_bindGroupLayout,
      .entryCount = bindGroupEntries.size(),
      .entries = bindGroupEntries.data(),
  };
  const auto bindGroup = g_device.CreateBindGroup(&bindGroupDescriptor);

  const wgpu::ComputePassDescriptor passDescriptor{
      .label = "Depth Peek Compute Pass",
      .timestampWrites = webgpu::gpu_prof::pass_writes("Depth peek"),
  };
  const auto pass = cmd.BeginComputePass(&passDescriptor);
  pass.SetPipeline(g_pipeline);
  pass.SetBindGroup(0, bindGroup);
  pass.DispatchWorkgroups((dstSize.x + WorkgroupSizeX - 1) / WorkgroupSizeX,
                          (dstSize.y + WorkgroupSizeY - 1) / WorkgroupSizeY);
  pass.End();

  cmd.CopyBufferToBuffer(storageBuffer, 0, readbackBuffer, 0, byteSize);

  if (colorBuffer) {
    const wgpu::TexelCopyTextureInfo src{.texture = colorTexture, .origin = {.x = cropX, .y = cropY}};
    const wgpu::TexelCopyBufferInfo dst{
        .layout = {.offset = 0, .bytesPerRow = colorRowBytes, .rowsPerImage = colorHeight},
        .buffer = colorBuffer,
    };
    const wgpu::Extent3D extent{.width = colorWidth, .height = colorHeight, .depthOrArrayLayers = 1};
    cmd.CopyTextureToBuffer(&src, &dst, &extent);
  }
}

void after_submit() noexcept {
  if (!g_enabled) {
    return;
  }

  std::vector<PendingMap> pendingMaps;
  {
    std::lock_guard lock{g_mutex};
    for (size_t i = 0; i < g_slots.size(); ++i) {
      auto& slot = g_slots[i];
      if (slot.state != SlotState::CopySubmitted) {
        continue;
      }
      slot.state = SlotState::MapPending;
      slot.depthMapped = slot.colorMapped = false;
      slot.pendingMaps = slot.withColor ? 2 : 1;
      pendingMaps.push_back({
          .slotIdx = i,
          .readbackBuffer = slot.readbackBuffer,
          .byteSize = slot.byteSize,
      });
      if (slot.withColor) {
        pendingMaps.push_back({
            .slotIdx = i,
            .readbackBuffer = slot.colorBuffer,
            .byteSize = slot.colorBuffer.GetSize(),
            .color = true,
        });
      }
    }
  }

  for (const auto& pending : pendingMaps) {
    pending.readbackBuffer.MapAsync(
        wgpu::MapMode::Read, 0, pending.byteSize, wgpu::CallbackMode::AllowSpontaneous,
        [slotIdx = pending.slotIdx, color = pending.color](wgpu::MapAsyncStatus status, wgpu::StringView message) {
          complete_slot(slotIdx, color, status, message);
        });
  }
}

namespace testing {
void reset() noexcept {
  std::lock_guard lock{g_mutex};
  g_snapshotRequested = false;
  g_nextSlot = 0;
  g_nextSnapshotTime = {};
  g_latest = {};
  for (auto& slot : g_slots) {
    slot.state = SlotState::Available;
  }
}

bool snapshot_requested() noexcept {
  std::lock_guard lock{g_mutex};
  return g_snapshotRequested;
}

void set_latest(uint32_t width, uint32_t height, const std::vector<uint32_t>& data) {
  std::lock_guard lock{g_mutex};
  g_latest.width = width;
  g_latest.height = height;
  g_latest.data = data;
}
} // namespace testing

} // namespace aurora::gfx::depth_peek
