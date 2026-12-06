#pragma once
#include <array>
#include <cstddef>
#include <cstdint>
#include <memory>

namespace rex::graphics::gta4_native {

// Worker-local, batch-scoped cache. A hash only selects a slot; the full
// recipe must compare equal. Only successful immutable sampler results enter.
template<class Sampler, size_t Slots = 512>
class NativeMetalSamplerMemo {
 public:
  using Key = std::array<uint32_t, 9>;
  static_assert(Slots && (Slots & (Slots-1)) == 0);
  std::shared_ptr<const Sampler> Find(const Key& key) const {
    const auto& slot = slots_[Index(key)];
    return slot.owner && slot.key == key ? slot.owner : nullptr;
  }
  void Store(const Key& key, const std::shared_ptr<const Sampler>& owner) {
    if (owner) slots_[Index(key)] = {key, owner};
  }
  void Clear() {
    for (auto& slot : slots_) slot.owner.reset();
  }
 private:
  struct Slot { Key key{}; std::shared_ptr<const Sampler> owner; };
  std::array<Slot, Slots> slots_{};
  static size_t Index(const Key& key) {
    uint64_t hash = 14695981039346656037ull;
    for (uint32_t word : key) {
      hash ^= word;
      hash *= 1099511628211ull;
    }
    return size_t(hash ^ (hash >> 32)) & (Slots-1);
  }
};
} // namespace rex::graphics::gta4_native
