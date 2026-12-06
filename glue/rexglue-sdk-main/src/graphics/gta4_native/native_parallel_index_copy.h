#pragma once

#include <cstddef>
#include <cstdint>
#include <future>

namespace native_parallel_index_copy {

// One optional helper, with disjoint destination ranges and no additional
// payload allocation. The caller must retain both buffers until this returns.
// A failed launch or worker exception leaves the caller free to redo the copy.
inline constexpr std::size_t kMinimumBytes = 512 * 1024;

template <typename Copy>
bool TryCopy(std::uint8_t* destination, const std::uint8_t* source,
             std::size_t size, bool index32, Copy copy) {
  if (size < kMinimumBytes) return false;
  // A cache-line-sized split is also aligned to both index element sizes.
  const std::size_t split = (size / 2) & ~std::size_t(63);
  try {
    auto helper = std::async(std::launch::async, [=] {
      copy(destination + split, source + split, size - split, index32, split);
    });
    copy(destination, source, split, index32, 0);
    helper.get();
    return true;
  } catch (...) {
    // A launch::async future joins on destruction, including stack unwinding.
    // No background write can outlive this call.
    return false;
  }
}

}  // namespace native_parallel_index_copy
