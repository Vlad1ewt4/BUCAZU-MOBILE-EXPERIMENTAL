#pragma once

#include <atomic>
#include <cstdint>
#include <limits>

namespace rex::filesystem::detail {

// Advisory only: never substitutes for the actual read or its result.
class IosArchiveReadAhead {
 public:
  struct Hint {
    uint64_t offset = 0;
    uint32_t count = 0;
  };

  static constexpr uint64_t kWindow = 128 * 1024;
  static constexpr uint64_t kMinimumArchiveSize = 1024 * 1024;
  static constexpr uint64_t kLowWatermark = 32 * 1024;

  Hint Observe(uint64_t file_size, uint64_t offset, uint64_t bytes) {
    if (file_size < kMinimumArchiveSize || bytes == 0 ||
        offset > file_size || bytes > file_size - offset) {
      return {};
    }
    const uint64_t end = offset + bytes;
    const uint64_t previous =
        previous_end_.exchange(end, std::memory_order_relaxed);
    if (previous != offset || file_size - end < 4096) {
      return {};
    }

    // Do not advise every 4 KiB scatter read. Refill when only a small
    // portion of the preceding window remains; a distant seek starts anew.
    uint64_t advised = advised_end_.load(std::memory_order_relaxed);
    uint64_t start = end;
    if (advised > end && advised - end <= kWindow) {
      if (advised - end > kLowWatermark) {
        return {};
      }
      start = advised;
    }
    const uint64_t left = file_size - start;
    if (left < 4096) {
      return {};
    }
    const uint32_t count =
        static_cast<uint32_t>(left < kWindow ? left : kWindow);
    if (!advised_end_.compare_exchange_strong(advised, start + count,
                                               std::memory_order_relaxed)) {
      return {};
    }
    return {start, count};
  }

 private:
  std::atomic<uint64_t> previous_end_{std::numeric_limits<uint64_t>::max()};
  std::atomic<uint64_t> advised_end_{0};
};

}  // namespace rex::filesystem::detail
