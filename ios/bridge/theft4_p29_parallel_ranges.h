#pragma once
#include <cstddef>
#include <utility>
namespace theft4 {
// Balanced contiguous partitions preserve locality and give disjoint writes.
inline constexpr std::pair<std::size_t,std::size_t> P29Split(std::size_t n,std::size_t lane) noexcept {
  const auto mid=n/2+n%2;
  return lane==0?std::pair<std::size_t,std::size_t>{0,mid}:
                 std::pair<std::size_t,std::size_t>{mid,n};
}
}
