#pragma once
#include <cstdint>

namespace theft4::metal {
struct P38DepthViewShape {
  bool enabled;
  bool depth_aspect;
  bool texture_2d_view;
  bool texture_2d_storage;
  bool native_depth32_float;
  bool identity_swizzle;
  bool format_matches;
  uint32_t samples;
  uint32_t storage_levels;
  uint32_t storage_layers;
  uint32_t view_level;
  uint32_t view_levels;
  uint32_t view_slice;
  uint32_t view_slices;
};

// Reuse the original Metal texture only when a sampled depth view is exactly
// the complete, native, single-sample 2D allocation. Every reinterpretation
// or subresource view stays on the existing Metal view-creation path.
constexpr bool P38CanReuseDepthTexture(const P38DepthViewShape& s) noexcept {
  return s.enabled && s.depth_aspect && s.texture_2d_view && s.texture_2d_storage &&
      s.native_depth32_float && s.identity_swizzle && s.format_matches &&
      s.samples == 1 && s.storage_levels == 1 && s.storage_layers == 1 &&
      s.view_level == 0 && s.view_levels == 1 && s.view_slice == 0 && s.view_slices == 1;
}
}  // namespace theft4::metal