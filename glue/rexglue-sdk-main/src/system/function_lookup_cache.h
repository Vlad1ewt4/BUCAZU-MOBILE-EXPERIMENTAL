#pragma once
#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>

namespace rex::runtime::function_lookup {

// A token is unique across dispatcher instances as well as table mutations.
// Zero means an outer mutation is in progress: readers must take the lock.
inline std::atomic<uint64_t> next_epoch{1};
inline uint64_t NewEpoch() {
  return next_epoch.fetch_add(1, std::memory_order_relaxed);
}

// Construct only while holding the dispatcher's recursive mutex. Nested
// SetFunction/UnregisterModule calls must not publish a partially built table.
class Mutation {
 public:
  explicit Mutation(std::atomic<uint64_t>& epoch)
      : epoch_(epoch), outer_(epoch.exchange(0, std::memory_order_acq_rel) != 0) {}
  ~Mutation() {
    if (outer_) epoch_.store(NewEpoch(), std::memory_order_release);
  }
  Mutation(const Mutation&) = delete;
  Mutation& operator=(const Mutation&) = delete;

 private:
  std::atomic<uint64_t>& epoch_;
  bool outer_;
};

// Bounded positive-only cache, owned exclusively by the calling thread.
// Exact address and epoch checks prevent collisions or stale registrations.
template<class Function>
class Cache {
 public:
  Function* Find(uint32_t address, uint64_t epoch) const {
    if (!epoch) return nullptr;
    const auto& entry = entries_[Slot(address)];
    return entry.epoch == epoch && entry.address == address ? entry.function : nullptr;
  }
  void Remember(uint32_t address, uint64_t epoch, Function* function) {
    if (epoch && function) entries_[Slot(address)] = {epoch, address, function};
  }

 private:
  static constexpr size_t Slot(uint32_t address) {
    return ((address >> 2) ^ (address >> 10)) & 63u;
  }
  struct Entry {
    uint64_t epoch = 0;
    uint32_t address = 0;
    Function* function = nullptr;
  };
  std::array<Entry, 64> entries_{};
};

}  // namespace rex::runtime::function_lookup
