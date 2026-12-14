#pragma once

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <span>

namespace rex::graphics::gta4_native {

// Weak, worker-local memo of already prepared sampled images. Hashes only
// select a candidate: no two different payloads or upload layouts can alias.
// No additional ownership of image bytes or GPU textures is introduced.
template<class Image>
class NativeMetalImageMemo {
 public:
  static constexpr size_t kSlots = 1024;
  static constexpr size_t kMaxBytes = 1024 * 1024;

  std::shared_ptr<const Image> Find(
      uint64_t hash, const Image& image, std::span<const uint8_t> bytes,
      const std::array<uint64_t, 4>& conversion) {
    if (bytes.empty() || bytes.size() > kMaxBytes) return {};
    const auto& slot = slots_[Index(hash, bytes.size())];
    if (slot.hash == hash) {
      if (auto previous = slot.image.lock()) {
        if (previous->source && previous->source->conversion == conversion &&
            previous->format == image.format && previous->kind == image.kind &&
            previous->width == image.width && previous->height == image.height &&
            previous->depth == image.depth && previous->layers == image.layers &&
            previous->levels == image.levels && previous->swizzle == image.swizzle &&
            previous->mips == image.mips &&
            previous->source->Data().size() == bytes.size() &&
            (previous->source->Data().data() == bytes.data() ||
             std::equal(bytes.begin(), bytes.end(), previous->source->Data().begin()))) {
          ++hits_;
          return previous;
        }
      }
    }
    ++misses_;
    return {};
  }

  void Remember(uint64_t hash, const std::shared_ptr<const Image>& image) {
    if (!image || !image->source) return;
    const auto size = image->source->Data().size();
    if (!size || size > kMaxBytes) return;
    slots_[Index(hash, size)] = {hash, image};
  }

  uint64_t Hits() const { return hits_; }
  uint64_t Misses() const { return misses_; }

 private:
  struct Slot {
    uint64_t hash = 0;
    std::weak_ptr<const Image> image;
  };
  static size_t Index(uint64_t hash, size_t bytes) {
    hash ^= uint64_t(bytes) * 0x9e3779b97f4a7c15ull;
    hash ^= hash >> 33;
    hash *= 0xff51afd7ed558ccdull;
    hash ^= hash >> 33;
    return size_t(hash) & (kSlots - 1);
  }
  std::array<Slot, kSlots> slots_{};
  uint64_t hits_ = 0, misses_ = 0;
};

}  // namespace rex::graphics::gta4_native
