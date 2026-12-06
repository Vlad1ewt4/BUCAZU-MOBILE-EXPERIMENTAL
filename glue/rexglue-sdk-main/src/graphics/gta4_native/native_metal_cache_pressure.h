#pragma once

#include <algorithm>
#include <cstddef>
#include <cstdint>

namespace rex::graphics::gta4_native {

// Worker-owned, one-shot recovery for immutable CPU payload caches. A warning
// requests a bounded amount of additional eviction, not a permanently smaller
// cache (which could repeatedly evict resources that the next frame needs).
// Accepted plans keep their own strong references; cache eviction alone does
// not guarantee an immediate reduction in process footprint.
class NativeMetalCachePressure {
 public:
  static constexpr size_t kMiB = 1024 * 1024;
  static constexpr size_t kFloor = 128 * kMiB;
  static constexpr size_t kRequest = 64 * kMiB;
  static constexpr size_t kFrameBytes = 8 * kMiB;
  static constexpr size_t kFrameEntries = 8;

  bool Observe(uint64_t warning, size_t resident) {
    if (warning == seen_) return false;
    seen_ = warning;
    remaining_ = resident > kFloor ? std::min(kRequest, resident - kFloor) : 0;
    return true;
  }

  template<class Buffers, class Images>
  size_t Trim(Buffers& buffers, Images& images) {
    if (!remaining_) return 0;
    size_t resident = buffers.bytes() + images.bytes();
    const size_t initial = resident;
    size_t evictions = 0;
    while (remaining_ && resident > kFloor && evictions < kFrameEntries &&
           initial - resident < kFrameBytes) {
      const auto* buffer = buffers.Oldest();
      const auto* image = images.Oldest();
      const size_t allowed = std::min({remaining_, resident - kFloor,
                                       kFrameBytes - (initial - resident)});
      const bool buffer_fits = buffer && buffers.OldestBytes() <= allowed;
      const bool image_fits = image && images.OldestBytes() <= allowed;
      if (!buffer_fits && !image_fits) break;
      const bool removed = image_fits && (!buffer_fits || image->used < buffer->used)
          ? images.EvictOldest() : buffers.EvictOldest();
      if (!removed) break;
      ++evictions;
      const size_t after = buffers.bytes() + images.bytes();
      const size_t freed = resident - after;
      remaining_ -= std::min(remaining_, freed);
      resident = after;
    }
    // Never split a resource or exceed either byte budget. Stop when the
    // floor is reached or neither queue can reclaim bytes in this pass.
    if (resident <= kFloor || initial == resident) remaining_ = 0;
    return evictions;
  }

  size_t remaining() const { return remaining_; }

 private:
  uint64_t seen_ = 0;
  size_t remaining_ = 0;
};

}  // namespace rex::graphics::gta4_native
